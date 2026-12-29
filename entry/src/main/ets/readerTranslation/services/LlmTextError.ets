// Preserve the chapter service's public error name and instanceof checks.
export class LlmTextError extends Error {
  readonly codes: string[]
  retryBytes?: number

  constructor(message: string, codes: string[] = []) {
    super(message)
    this.name = 'ChapterOrderModelError'
    this.codes = codes
  }
}
