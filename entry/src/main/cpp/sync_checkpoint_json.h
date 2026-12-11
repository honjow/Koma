#ifndef KOMA_SYNC_CHECKPOINT_JSON_H
#define KOMA_SYNC_CHECKPOINT_JSON_H

#include <cstddef>
#include <string_view>
#include <type_traits>
#include <utility>
#include <vector>

namespace koma::sync {
struct ArchiveGroupsRange {
    size_t start = 0;
    size_t end = 0;
};

struct SyncPayloadRange {
    bool archive = false;
    size_t start = 0;
    size_t end = 0;
    // Each pair encloses complete comma-separated rows without the brackets.
    std::vector<ArchiveGroupsRange> batches;
};

// Keep JSON.parse as the fallback for shapes outside the app's ordinary
// checkpoint encoding, such as escaped or repeated archive member names.
template <class Unit = char16_t>
class CheckpointArchiveScanner {
public:
    explicit CheckpointArchiveScanner(std::basic_string_view<Unit> text) : text_(text) {}

    bool Read(std::vector<ArchiveGroupsRange> &ranges)
    {
        if (!ReadObject(0, ObjectKind::Checkpoint, ranges, nullptr)) {
            return false;
        }
        SkipSpace();
        return pos_ == text_.size();
    }

    bool ReadPayloads(std::vector<SyncPayloadRange> &payloads)
    {
        payloads_ = &payloads;
        std::vector<ArchiveGroupsRange> archives;
        return Read(archives);
    }

private:
    enum class ObjectKind { Ordinary, Checkpoint, Archive, Connection, Intent, Group };
    static constexpr size_t MAX_DEPTH = 128;
    static constexpr size_t BATCH_CHARS = 64 * 1024;
    std::basic_string_view<Unit> text_;
    size_t pos_ = 0;
    std::vector<SyncPayloadRange> *payloads_ = nullptr;

    void SkipSpace()
    {
        while (pos_ < text_.size()) {
            const auto c = text_[pos_];
            if (c != u' ' && c != u'\t' && c != u'\n' && c != u'\r') {
                break;
            }
            ++pos_;
        }
    }

    Unit Peek()
    {
        SkipSpace();
        return pos_ < text_.size() ? text_[pos_] : u'\0';
    }

    bool Take(char16_t c)
    {
        if (Peek() != c) {
            return false;
        }
        ++pos_;
        return true;
    }

    static bool Digit(Unit c)
    {
        return c >= u'0' && c <= u'9';
    }

    static bool Hex(Unit c)
    {
        return Digit(c) || (c >= u'a' && c <= u'f') || (c >= u'A' && c <= u'F');
    }

    bool ReadString(bool *escaped = nullptr)
    {
        if (!Take(u'"')) {
            return false;
        }
        while (pos_ < text_.size()) {
            const auto c = text_[pos_++];
            if (c == u'"') {
                return true;
            }
            if (static_cast<unsigned int>(static_cast<std::make_unsigned_t<Unit>>(c)) < u' ') {
                return false;
            }
            if (c != u'\\') {
                continue;
            }
            if (escaped != nullptr) {
                *escaped = true;
            }
            if (pos_ == text_.size()) {
                return false;
            }
            const auto escape = text_[pos_++];
            if (escape == u'u') {
                for (int digit = 0; digit < 4; ++digit) {
                    if (pos_ == text_.size() || !Hex(text_[pos_++])) {
                        return false;
                    }
                }
            } else if (std::u16string_view(u"\"\\/bfnrt").find(escape) == std::u16string_view::npos) {
                return false;
            }
        }
        return false;
    }

    Unit Current() const
    {
        return pos_ < text_.size() ? text_[pos_] : u'\0';
    }

    bool ReadDigits()
    {
        const auto start = pos_;
        while (Digit(Current())) {
            ++pos_;
        }
        return pos_ > start;
    }

    bool ReadNumber()
    {
        if (Current() == u'-') {
            ++pos_;
        }
        if (Current() == u'0') {
            ++pos_;
        } else if (!ReadDigits()) {
            return false;
        }
        if (Current() == u'.') {
            ++pos_;
            if (!ReadDigits()) {
                return false;
            }
        }
        if (Current() == u'e' || Current() == u'E') {
            ++pos_;
            if (Current() == u'+' || Current() == u'-') {
                ++pos_;
            }
            return ReadDigits();
        }
        return true;
    }

    static bool Equal(std::basic_string_view<Unit> key, std::string_view literal)
    {
        if (key.size() != literal.size()) return false;
        for (size_t index = 0; index < literal.size(); ++index) {
            if (key[index] != static_cast<Unit>(literal[index])) return false;
        }
        return true;
    }

    bool ReadLiteral(std::string_view literal)
    {
        if (!Equal(text_.substr(pos_, literal.size()), literal)) {
            return false;
        }
        pos_ += literal.size();
        return true;
    }

    bool ReadObject(size_t depth, ObjectKind kind, std::vector<ArchiveGroupsRange> &ranges, ArchiveGroupsRange *groups)
    {
        if (depth >= MAX_DEPTH || !Take(u'{')) {
            return false;
        }
        if (Take(u'}')) {
            return true;
        }
        bool sawTarget = false;
        std::vector<std::basic_string_view<Unit>> keys;
        do {
            SkipSpace();
            const auto start = pos_;
            bool escaped = false;
            if (!ReadString(kind == ObjectKind::Ordinary ? nullptr : &escaped) || escaped) {
                return false;
            }
            const auto key = text_.substr(start, pos_ - start);
            if (payloads_ != nullptr && kind != ObjectKind::Ordinary) {
                for (auto previous : keys) {
                    if (previous == key) return false;
                }
                keys.push_back(key);
            }
            if (!Take(u':')) {
                return false;
            }
            const bool rootArchives = kind == ObjectKind::Checkpoint && Equal(key, "\"archives\"");
            const bool archiveGroups = kind == ObjectKind::Archive && Equal(key, "\"groups\"");
            if (rootArchives || archiveGroups) {
                if (sawTarget) {
                    return false;
                }
                sawTarget = true;
                if (Peek() == u'[') {
                    const auto valueStart = pos_;
                    if (!ReadArray(depth + 1, rootArchives ? ObjectKind::Archive : ObjectKind::Ordinary, ranges)) {
                        return false;
                    }
                    if (archiveGroups) {
                        *groups = {valueStart, pos_};
                        if (payloads_ != nullptr) payloads_->push_back({true, valueStart, pos_, {}});
                    }
                    continue;
                }
            }
            if (payloads_ != nullptr && !ReadMember(depth + 1, kind, key, ranges)) return false;
            if (payloads_ != nullptr) continue;
            if (!ReadValue(depth + 1, ranges)) {
                return false;
            }
        } while (Take(u','));
        return Take(u'}');
    }

    bool ReadMember(size_t depth, ObjectKind kind, std::basic_string_view<Unit> key, std::vector<ArchiveGroupsRange> &ranges)
    {
        if (Peek() == u'{') {
            if ((kind == ObjectKind::Checkpoint && Equal(key, "\"active\"")) ||
                (kind == ObjectKind::Intent && Equal(key, "\"connection\""))) {
                return ReadObject(depth, ObjectKind::Connection, ranges, nullptr);
            }
            if (kind == ObjectKind::Checkpoint && Equal(key, "\"intent\"")) {
                return ReadObject(depth, ObjectKind::Intent, ranges, nullptr);
            }
        }
        if (Peek() == u'[') {
            if (kind == ObjectKind::Group && (Equal(key, "\"facts\"") || Equal(key, "\"baseline\""))) {
                SyncPayloadRange payload;
                payload.start = pos_;
                if (!ReadArray(depth, ObjectKind::Ordinary, ranges, &payload.batches)) return false;
                payload.end = pos_;
                if (!payload.batches.empty()) payloads_->push_back(std::move(payload));
                return true;
            }
            if ((kind == ObjectKind::Connection && Equal(key, "\"groups\"")) ||
                (kind == ObjectKind::Intent && Equal(key, "\"staged\""))) {
                return ReadArray(depth, ObjectKind::Group, ranges);
            }
            if (kind == ObjectKind::Checkpoint) {
                if (Equal(key, "\"archivedIntents\"") || Equal(key, "\"replanIntents\"")) {
                    return ReadArray(depth, ObjectKind::Intent, ranges);
                }
                if (Equal(key, "\"stagedRecovery\"")) {
                    return ReadArray(depth, ObjectKind::Connection, ranges);
                }
            }
        }
        return ReadValue(depth, ranges);
    }

    bool ReadArray(size_t depth, ObjectKind entries, std::vector<ArchiveGroupsRange> &ranges,
                   std::vector<ArchiveGroupsRange> *batches = nullptr)
    {
        if (depth >= MAX_DEPTH || !Take(u'[')) {
            return false;
        }
        if (Take(u']')) {
            return true;
        }
        size_t batchStart = pos_;
        size_t batchEnd = 0;
        do {
            SkipSpace();
            const size_t rowStart = pos_;
            ArchiveGroupsRange groups;
            if (entries != ObjectKind::Ordinary && Peek() == u'{') {
                if (!ReadObject(depth + 1, entries, ranges, &groups)) return false;
            } else if (!ReadValue(depth + 1, ranges)) {
                return false;
            }
            if (entries == ObjectKind::Archive) ranges.push_back(groups);
            if (batches != nullptr) {
                if (batchEnd != 0 && pos_ - batchStart > BATCH_CHARS) {
                    batches->push_back({batchStart, batchEnd});
                    batchStart = rowStart;
                }
                batchEnd = pos_;
            }
        } while (Take(u','));
        if (batches != nullptr) batches->push_back({batchStart, batchEnd});
        return Take(u']');
    }

    bool ReadValue(size_t depth, std::vector<ArchiveGroupsRange> &ranges)
    {
        switch (Peek()) {
            case u'{': return ReadObject(depth, ObjectKind::Ordinary, ranges, nullptr);
            case u'[': return ReadArray(depth, ObjectKind::Ordinary, ranges);
            case u'"': return ReadString();
            case u't': return ReadLiteral("true");
            case u'f': return ReadLiteral("false");
            case u'n': return ReadLiteral("null");
            default: return ReadNumber();
        }
    }
};
}
#endif
