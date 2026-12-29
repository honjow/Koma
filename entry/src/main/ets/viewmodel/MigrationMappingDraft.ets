import { approvedChapterMappingMap, ChapterMappingSuggestion, defaultChapterMappingChecked,
  MappingChapter } from '../readerTranslation/services/MigrationChapterMappingAiService'

export interface MappingChoice {
  proposal: ChapterMappingSuggestion
  checked: boolean
  manual: boolean
}

export function manualChoice(source: string, target: string | null): MappingChoice {
  return { proposal: { source, target, confidence: 'none', reason: '' }, checked: target !== null, manual: target !== null }
}

// The model never gets to replace a manual choice or claim its destination.
// A deselected proposal can be reused, but must be checked for collisions on re-selection.
export function suggestedChoices(previous: MappingChoice[], suggestions: ChapterMappingSuggestion[]): MappingChoice[] {
  const reserved = new Set<string>()
  for (const row of previous) {
    if (row.manual && row.checked && row.proposal.target !== null) reserved.add(row.proposal.target)
  }
  return previous.map((row: MappingChoice): MappingChoice => {
    if (row.manual) return row
    const proposal = suggestions.find((item: ChapterMappingSuggestion): boolean => item.source === row.proposal.source)
    if (!proposal || (proposal.target !== null && reserved.has(proposal.target))) return manualChoice(row.proposal.source, null)
    return { proposal, checked: defaultChapterMappingChecked(proposal), manual: false }
  })
}

export function targetFree(choices: MappingChoice[], source: string, target: string): boolean {
  return !choices.some((choice: MappingChoice): boolean =>
    choice.checked && choice.proposal.source !== source && choice.proposal.target === target)
}

export function approvedChoices(choices: MappingChoice[], sources: MappingChapter[], targets: MappingChapter[]): Map<string, string> {
  return approvedChapterMappingMap(choices.filter((choice: MappingChoice): boolean => choice.checked)
    .map((choice: MappingChoice): ChapterMappingSuggestion => choice.proposal), sources, targets)
}
