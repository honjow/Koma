// Keep the raw UTF-16 limit even when whitespace folds. File: and // can be ordinary chapter labels.
export function migrationAiText(value: string, limit: number, optional: boolean = false): string {
  if (typeof value !== 'string' || value.length > limit || /[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(value)) {
    throw new Error('text_ai_invalid_input')
  }
  const text = value.replace(/[\t\r\n]+/g, ' ').trim()
  // Match compatibility forms without rewriting the displayed title. Also guard single-slash file paths.
  const probe = text.normalize('NFKC')
  if ((!optional && !text) || /(?:https?|ftp|content):\/\/|file:\/\S|www\./i.test(probe) ||
    /mailto:[^@\s]+@|data:[a-z0-9.+_-]+\/[a-z0-9.+_-]+[;,]/i.test(probe) ||
    /(?:^|\s)\/\/[a-z0-9-]+(?:\.[a-z0-9-]+)+/i.test(probe) ||
    /(?:bearer\s+|(?:cookie|authorization|api[_-]?key|password|token)\s*[:=]\s*)\S+/i.test(probe)) {
    throw new Error('text_ai_invalid_input')
  }
  return text
}
