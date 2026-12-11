#include "sync_checkpoint_json.h"

#include <cassert>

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
}
