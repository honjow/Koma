export const READER_INDICATOR_GROUP_TITLE: string = 'reader_indicators_title'

export interface ReaderIndicatorValues {
  showPageNumber: boolean
  showEnhancementIndicator: boolean
  showReaderClock: boolean
  showReaderBattery: boolean
}

export interface ReaderIndicatorOption {
  read: (values: ReaderIndicatorValues) => boolean
  write: (values: ReaderIndicatorValues, enabled: boolean) => void
  rowKey: string
  titleKey: string
  detailKey: string
  leadingIcon: Resource
}

/** Shared row order and wording for global defaults and per-work settings. */
export const READER_INDICATOR_OPTIONS: ReaderIndicatorOption[] = [
  { read: (values: ReaderIndicatorValues): boolean => values.showPageNumber,
    write: (values: ReaderIndicatorValues, enabled: boolean): void => { values.showPageNumber = enabled },
    rowKey: 'reader-show-page-number', titleKey: 'reader_show_page_number_title',
    detailKey: 'reader_show_page_number_detail', leadingIcon: $r('sys.symbol.list_number') },
  { read: (values: ReaderIndicatorValues): boolean => values.showEnhancementIndicator,
    write: (values: ReaderIndicatorValues, enabled: boolean): void => { values.showEnhancementIndicator = enabled },
    rowKey: 'reader-show-enhancement-indicator',
    titleKey: 'reader_show_enhancement_indicator_title', detailKey: 'reader_show_enhancement_indicator_detail',
    leadingIcon: $r('sys.symbol.AI_hd_rectangle') },
  { read: (values: ReaderIndicatorValues): boolean => values.showReaderClock,
    write: (values: ReaderIndicatorValues, enabled: boolean): void => { values.showReaderClock = enabled },
    rowKey: 'reader-show-clock', titleKey: 'reader_show_clock_title',
    detailKey: 'reader_indicator_immersive_detail', leadingIcon: $r('sys.symbol.clock') },
  { read: (values: ReaderIndicatorValues): boolean => values.showReaderBattery,
    write: (values: ReaderIndicatorValues, enabled: boolean): void => { values.showReaderBattery = enabled },
    rowKey: 'reader-show-battery', titleKey: 'reader_show_battery_title',
    detailKey: 'reader_indicator_immersive_detail', leadingIcon: $r('sys.symbol.battery_100percent') },
]

export function readerIndicatorValues(values: ReaderIndicatorValues): ReaderIndicatorValues {
  return {
    showPageNumber: values.showPageNumber,
    showEnhancementIndicator: values.showEnhancementIndicator,
    showReaderClock: values.showReaderClock,
    showReaderBattery: values.showReaderBattery,
  }
}
