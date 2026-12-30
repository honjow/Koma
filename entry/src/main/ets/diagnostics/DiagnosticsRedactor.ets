export interface DiagnosticLogEntry {
  ts: number
  level: string
  category: string
  event: string
  message: string
}

/** Only operational metadata belongs in diagnostics, never request/response bodies. */
interface DiagnosticErrorFields {
  code?: string | number
}

export class DiagnosticsRedactor {
  // Logger, memory and file/export sinks repeat the same event. Only unchanged
  // values produced here that are stable under another redaction pass can
  // reuse a private snapshot. Return a fresh
  // copy even on a hit: neither callers nor getters can alter that snapshot.
  // Weak keys do not retain events after the existing log ring releases them.
  private static safeEvents: WeakMap<DiagnosticLogEntry, DiagnosticLogEntry> = new WeakMap<DiagnosticLogEntry, DiagnosticLogEntry>()

  // Providers may include URLs, cookies or asset aliases even in an error code.
  // Share this closed set with the dialog. Never classify arbitrary backup_* suffixes here.
  static credentialDetail(error: Error): string {
    try {
      const message = error.message
      const code = (error as DiagnosticErrorFields).code
      if (typeof code === 'number' && Number.isSafeInteger(code) && code > 0 && code <= 2147483647) return 'code_' + code
      if (DiagnosticsRedactor.knownCredentialDetail(message)) return message
    } catch (_) {}
    return 'unknown'
  }

  private static knownCredentialDetail(message: string): boolean {
    return ['backup_content_invalid', 'backup_cookie_write_failed', 'backup_cookie_rollback_failed',
      'backup_restore_not_active', 'reader_translation_configuration_invalid',
      'reader_translation_configuration_read_failed', 'reader_translation_configuration_write_failed',
      'remote_server_credential_write_failed',
      'remote_server_credential_read_failed', 'sync_local_state_not_prepared', 'sync_connection_changed',
      'sync_credential_read_failed', 'sync_credential_write_failed', 'sync_credentials_too_long',
      'sync_invalid_username', 'tracker_credential_read_failed', 'tracker_provider_configs_invalid',
      'sync_local_state_invalid', 'sync_credential_remove_failed', 'remote_server_credential_delete_failed',
      'tracker_credential_write_failed', 'tracker_credential_delete_failed', 'private_delete_failed',
      'private_restore_rollback_failed', 'private_read_failed', 'private_restore_busy', 'private_restore_failed', 'backup_credential_write_failed'].includes(message)
  }

  static errorSummary(error: Error): string {
    try {
      const fields = error as DiagnosticErrorFields
      const code = fields.code === undefined ? 'none' : DiagnosticsRedactor.safeToken(String(fields.code))
      const parts = typeof error.message === 'string' && error.message.startsWith('backup_credential_write_failed:') ?
        error.message.split(':') : []
      if (parts.length === 3 &&
        ['schema', 'package_identities', 'translation', 'remote_servers', 'webdav_connections', 'tracker',
          'source_credentials', 'source_web_sessions'].includes(parts[1]) &&
        (/^code_[1-9][0-9]{0,9}$/.test(parts[2]) || parts[2] === 'unknown' || DiagnosticsRedactor.knownCredentialDetail(parts[2]))) {
        return 'reason=' + parts[0] + ' stage=' + parts[1] + ' detail=' + parts[2]
      }
      if (parts.length) return 'reason=backup_credential_write_failed'
      const syncReason = /^(?:sync_partial:)?sync_(?:[a-z_]+|server_http_[1-5][0-9]{2})$/.test(error.message)
      const reason = syncReason || /^(?:reader_|koma_reader_|source_|backup_|download_|offline_download_queue_|mihon_backup_|cache_|file_|search_)[a-z0-9_]+$/.test(error.message) || ['missing_chapter_page', 'network_error', 'http_error', 'timeout', 'unsupported', 'not_found', 'invalid_request', 'parse_error'].includes(error.message)
        ? error.message : 'unclassified'
      // The first stack line repeats an arbitrary message. Keep only code frames, never that header.
      const frames = (error.stack || '').split('\n').filter((line: string) => /^\s*at\s/.test(line))
        .slice(0, 3).map((line: string) => DiagnosticsRedactor.sanitizeString(line.trim())).join(';')
      return 'name=' + DiagnosticsRedactor.safeToken(error.name) + ' code=' + code + ' reason=' + reason +
        (frames.length > 0 ? ' stack=' + frames : '')
    } catch (_error) {
      return 'reason=error_details_unavailable'
    }
  }

  static sanitizeEvent(entry: DiagnosticLogEntry): DiagnosticLogEntry {
    const previous = DiagnosticsRedactor.safeEvents.get(entry)
    if (previous !== undefined && entry.ts === previous.ts && entry.level === previous.level &&
      entry.category === previous.category && entry.event === previous.event && entry.message === previous.message) {
      const copy = DiagnosticsRedactor.copyEvent(previous)
      DiagnosticsRedactor.safeEvents.set(copy, previous)
      return copy
    }
    const safe: DiagnosticLogEntry = {
      ts: entry.ts > 0 ? entry.ts : Date.now(),
      level: DiagnosticsRedactor.safeToken(entry.level),
      category: DiagnosticsRedactor.safeToken(entry.category),
      event: DiagnosticsRedactor.safeToken(entry.event),
      message: DiagnosticsRedactor.sanitizeString(entry.message),
    }
    // Preserve the original handling of malformed runtime inputs, but never
    // treat mutable nested values as a reusable primitive-value snapshot.
    if (typeof safe.ts === 'number' && safe.ts > 0 && typeof safe.level === 'string' && typeof safe.category === 'string' &&
      typeof safe.event === 'string' && typeof safe.message === 'string' &&
      DiagnosticsRedactor.sanitizeString(safe.message) === safe.message) {
      DiagnosticsRedactor.safeEvents.set(safe, DiagnosticsRedactor.copyEvent(safe))
    }
    return safe
  }

  private static copyEvent(entry: DiagnosticLogEntry): DiagnosticLogEntry {
    return { ts: entry.ts, level: entry.level, category: entry.category, event: entry.event, message: entry.message }
  }

  static sanitizeString(value: string): string {
    let clean = value || ''
    if (/<(?:html|div|body|script)\b/i.test(clean) || /(?:payload|responseBody|requestBody)\s*[:=]/i.test(clean)) {
      return '<omitted>'
    }
    // Drop the whole header: a Cookie can contain several secrets separated by semicolons.
    clean = clean.replace(/\b(?:Cookie|Set-Cookie|Authorization)\s*[:=][^\r\n]*/gi, '<redacted-header>')
    clean = clean.replace(/\bBearer\s+[^\s;,]+/gi, 'Bearer <redacted>')
    clean = clean.replace(/\b(?:https?|socks5|file|datashare):\/\/[^\s]+/gi, '<url>')
    clean = clean.replace(/\bdata:[^\s]+/gi, '<data>')
    clean = clean.replace(/(["']?(?:password|passphrase|passwd|token|access_token|refresh_token|api[_-]?key|secret|credential|cookie|authorization)["']?\s*[:=]\s*)(?:"[^"\r\n]*"|'[^'\r\n]*'|[^\s;,}]+)/gi, '$1<redacted>')
    clean = clean.replace(/(?:\/data\/|\/storage\/|\/Users\/|\/private\/|\/tmp\/)[^\s]+/g, '<path>')
    clean = clean.replace(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi, '<email>')
    clean = clean.replace(/(\b(?:comic|chapter|manga|pageId|work|unit|path|uri|file|pkg|owner|id)\s*=\s*)[^\s,;]+/gi, '$1<omitted>')
    clean = clean.replace(/\b(?:msg|message|errorMessage)\s*=[^\r\n]*/gi, 'message=<omitted>')
    clean = clean.replace(/[\r\n\t]/g, ' ').trim()
    return clean.length > 220 ? clean.substring(0, 220) + '...' : clean
  }

  static safeToken(value: string): string {
    return (value || '').replace(/[^a-zA-Z0-9_.:-]/g, '_').substring(0, 80) || 'unknown'
  }
}
