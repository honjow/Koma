#ifndef KOMA_SYNC_CHECKPOINT_JSON_H
#define KOMA_SYNC_CHECKPOINT_JSON_H

#include <cstddef>
#include <string_view>
#include <vector>

namespace koma::sync {
struct ArchiveGroupsRange {
    size_t start = 0;
    size_t end = 0;
};

// Keep JSON.parse as the fallback for shapes outside the app's ordinary
// checkpoint encoding, such as escaped or repeated archive member names.
class CheckpointArchiveScanner {
public:
    explicit CheckpointArchiveScanner(std::u16string_view text) : text_(text) {}

    bool Read(std::vector<ArchiveGroupsRange> &ranges)
    {
        if (!ReadObject(0, ObjectKind::Checkpoint, ranges, nullptr)) {
            return false;
        }
        SkipSpace();
        return pos_ == text_.size();
    }

private:
    enum class ObjectKind { Ordinary, Checkpoint, Archive };
    static constexpr size_t MAX_DEPTH = 128;
    std::u16string_view text_;
    size_t pos_ = 0;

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

    char16_t Peek()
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

    static bool Digit(char16_t c)
    {
        return c >= u'0' && c <= u'9';
    }

    static bool Hex(char16_t c)
    {
        return Digit(c) || (c >= u'a' && c <= u'f') || (c >= u'A' && c <= u'F');
    }

    bool ReadString(bool *escaped = nullptr)
    {
        if (!Take(u'"')) {
            return false;
        }
        while (pos_ < text_.size()) {
            const char16_t c = text_[pos_++];
            if (c == u'"') {
                return true;
            }
            if (c < u' ') {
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

    char16_t Current() const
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

    bool ReadLiteral(std::u16string_view literal)
    {
        if (text_.substr(pos_, literal.size()) != literal) {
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
        do {
            SkipSpace();
            const auto start = pos_;
            bool escaped = false;
            if (!ReadString(kind == ObjectKind::Ordinary ? nullptr : &escaped) || escaped) {
                return false;
            }
            const auto key = text_.substr(start, pos_ - start);
            if (!Take(u':')) {
                return false;
            }
            const bool rootArchives = kind == ObjectKind::Checkpoint && key == u"\"archives\"";
            const bool archiveGroups = kind == ObjectKind::Archive && key == u"\"groups\"";
            if (rootArchives || archiveGroups) {
                if (sawTarget) {
                    return false;
                }
                sawTarget = true;
                if (Peek() == u'[') {
                    const auto valueStart = pos_;
                    if (!ReadArray(depth + 1, rootArchives, ranges)) {
                        return false;
                    }
                    if (archiveGroups) {
                        *groups = {valueStart, pos_};
                    }
                    continue;
                }
            }
            if (!ReadValue(depth + 1, ranges)) {
                return false;
            }
        } while (Take(u','));
        return Take(u'}');
    }

    bool ReadArray(size_t depth, bool archives, std::vector<ArchiveGroupsRange> &ranges)
    {
        if (depth >= MAX_DEPTH || !Take(u'[')) {
            return false;
        }
        if (Take(u']')) {
            return true;
        }
        do {
            if (archives) {
                ArchiveGroupsRange groups;
                if (Peek() == u'{') {
                    if (!ReadObject(depth + 1, ObjectKind::Archive, ranges, &groups)) {
                        return false;
                    }
                } else if (!ReadValue(depth + 1, ranges)) {
                    return false;
                }
                ranges.push_back(groups);
            } else if (!ReadValue(depth + 1, ranges)) {
                return false;
            }
        } while (Take(u','));
        return Take(u']');
    }

    bool ReadValue(size_t depth, std::vector<ArchiveGroupsRange> &ranges)
    {
        switch (Peek()) {
            case u'{': return ReadObject(depth, ObjectKind::Ordinary, ranges, nullptr);
            case u'[': return ReadArray(depth, false, ranges);
            case u'"': return ReadString();
            case u't': return ReadLiteral(u"true");
            case u'f': return ReadLiteral(u"false");
            case u'n': return ReadLiteral(u"null");
            default: return ReadNumber();
        }
    }
};
}
#endif
