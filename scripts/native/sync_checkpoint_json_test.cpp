#include "sync_checkpoint_json.h"

#include <cassert>
#include <string>

int main()
{
    using namespace koma::sync;
    constexpr std::u16string_view checkpoint =
        uR"({"active":{"groups":[{"value":"\"[archives]"}]},"archives":[{"kind":"🌙","groups" : [{"v":"a\\\"}]"},-2.1e+5,{"内":true}]},null,{"groups":[]},{}],"intent":{"connection":{"groups":[1]}}})";
    std::vector<ArchiveGroupsRange> ranges;
    assert(CheckpointArchiveScanner(checkpoint).Read(ranges));
    assert(ranges.size() == 4);
    assert(checkpoint.substr(ranges[0].start, ranges[0].end - ranges[0].start) ==
        uR"([{"v":"a\\\"}]"},-2.1e+5,{"内":true}])");
    assert(ranges[1].end == 0);
    assert(checkpoint.substr(ranges[2].start, ranges[2].end - ranges[2].start) == u"[]");
    assert(ranges[3].end == 0);

    // Fall back to JSON.parse for escaped/duplicate keys and for malformed
    // archive values. Invalid group contents must never be discarded as valid.
    for (std::u16string_view invalidOrLegacy : {
        uR"({"archive\u0073":[{"groups":[1]}]})",
        uR"({"archives":[{"grou\u0070s":[1]}]})",
        uR"({"archives":[{"groups":[1],"groups":[2]}]})",
        uR"({"archives":[],"archives":[{"groups":[1]}]})",
        uR"({"archives":[{"groups":[1,]}]})",
        uR"({"archives":[{"groups":[01]}]})",
        uR"({"archives":[{"groups":["\u12x4"]}]})",
        uR"({"archives":[{"groups":[{"a":true "b":null}]}]})",
        uR"({"archives":[{"groups":[]}]}false)",
    }) {
        ranges.clear();
        assert(!CheckpointArchiveScanner(invalidOrLegacy).Read(ranges));
    }

    const std::string longRow = "{\"value\":\"" + std::string(40000, 'x') + "漫画\"}";
    const std::string active = "{\"active\":{\"groups\":[{\"id\":\"reading\",\"baseline\":[" +
        longRow + ", " + longRow + "],\"facts\":[{\"key\":\"🌙\",\"nested\":{\"facts\":[7]}}],\"pending\":[2]}]},"
        "\"archives\":[{\"groups\":[{\"id\":\"reading\",\"facts\":[3]}]}]}";
    std::vector<SyncPayloadRange> payloads;
    assert(CheckpointArchiveScanner<char>(active).ReadPayloads(payloads));
    assert(payloads.size() == 3);
    assert(!payloads[0].archive && !payloads[1].archive && payloads[2].archive);
    assert(payloads[0].batches.size() == 2 && payloads[1].batches.size() == 1 && payloads[2].batches.empty());
    for (const auto &batch : payloads[0].batches) {
        assert(active.substr(batch.start, batch.end - batch.start) == longRow);
    }
    assert(active.substr(payloads[1].start, payloads[1].end - payloads[1].start) ==
        "[{\"key\":\"🌙\",\"nested\":{\"facts\":[7]}}]");
}
