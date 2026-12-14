import {
  SourceRuntimeCatalogItem,
  SourceRuntimeRegistry,
  SourceRuntimeRegistryInstalledSourceSummary,
} from '../sourceRuntime/SourceRuntimeRegistry'

// Browse owns one cache per mounted page. A source can be shown in both a
// shortcut and a language row. Check its local icon and build the route DTO
// once, when a row actually requests it, never for a folded or filtered group.
export class BrowseSourceCatalog {
  private current = new Map<string, SourceRuntimeRegistryInstalledSourceSummary>()
  private previous = new Map<string, SourceRuntimeRegistryInstalledSourceSummary>()

  reload(registry: SourceRuntimeRegistry): SourceRuntimeCatalogItem[] {
    const items = registry.listInstalledSourceCatalog()
    if (this.current.size > 0 || this.previous.size > 0) {
      const retained = new Map<string, SourceRuntimeRegistryInstalledSourceSummary>()
      for (const item of items) {
        const row = this.current.get(item.sourceId) ?? this.previous.get(item.sourceId)
        if (row !== undefined) retained.set(item.sourceId, row)
      }
      this.previous = retained
      this.current.clear()
    }
    return items
  }

  row(registry: SourceRuntimeRegistry, id: string): SourceRuntimeRegistryInstalledSourceSummary | undefined {
    const current = this.current.get(id)
    if (current !== undefined) return current
    const source = registry.installedSourceSummaryForId(id)
    if (source === undefined) return undefined
    // As in BrowseViewModel, keep an unchanged @Param across package
    // revisions only after comparing the complete, newly validated DTO.
    const before = this.previous.get(id)
    this.previous.delete(id)
    const result = before !== undefined && JSON.stringify(before) === JSON.stringify(source) ? before : source
    this.current.set(id, result)
    return result
  }
}
