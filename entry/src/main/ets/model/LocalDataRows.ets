import { relationalStore } from '@kit.ArkData'

export type LocalColumnValue = string | number | null
export type LocalDataReader = relationalStore.RdbStore | relationalStore.Transaction

/** @throws 数据库游标读取失败时向调用者传播，不将失败解释为数据库空值。 */
export function textColumn(rows: relationalStore.ResultSet, index: number): string | undefined {
  return rows.isColumnNull(index) ? undefined : rows.getString(index)
}

/** @throws 游标读取失败时向调用者传播，不将失败解释为数据库空值。 */
export function integerColumn(rows: relationalStore.ResultSet, index: number): number | undefined {
  return rows.isColumnNull(index) ? undefined : rows.getLong(index)
}

/** @throws 游标读取失败时向调用者传播，不将失败解释为数据库空值。 */
export function realColumn(rows: relationalStore.ResultSet, index: number): number | undefined {
  return rows.isColumnNull(index) ? undefined : rows.getDouble(index)
}

/** @throws 游标读取失败时向调用者传播。 */
export function booleanColumn(rows: relationalStore.ResultSet, index: number): boolean | undefined {
  const value = integerColumn(rows, index)
  return value === undefined ? undefined : value !== 0
}

export function booleanValue(value: boolean | undefined): number | null {
  return value === undefined ? null : (value ? 1 : 0)
}

/** Copy a hot catalog row across ArkData once. Fall back to the original
 * cursor conversion for older values stored with a different SQLite type. */
export class LocalRecord {
  private readonly values: relationalStore.RowData
  private readonly row: relationalStore.ResultSet

  /** @throws 当前行读取失败时向调用者传播。 */
  constructor(row: relationalStore.ResultSet) {
    this.row = row
    this.values = row.getCurrentRowData()
  }

  /** @throws 旧类型回退读取失败时向调用者传播。 */
  string(index: number): string {
    const value = this.values[index]
    return typeof value === 'string' ? value : this.row.getString(index)
  }

  /** @throws 旧类型回退读取失败时向调用者传播。 */
  text(index: number): string | undefined {
    return this.values[index] === null ? undefined : this.string(index)
  }

  /** @throws 旧类型回退读取失败时向调用者传播。 */
  long(index: number): number {
    const value = this.values[index]
    return typeof value === 'number' && Number.isSafeInteger(value) ? value : this.row.getLong(index)
  }

  /** @throws 旧类型回退读取失败时向调用者传播。 */
  integer(index: number): number | undefined {
    return this.values[index] === null ? undefined : this.long(index)
  }

  /** @throws 旧类型回退读取失败时向调用者传播。 */
  real(index: number): number | undefined {
    const value = this.values[index]
    return value === null ? undefined : typeof value === 'number' ? value : this.row.getDouble(index)
  }

  /** @throws 旧类型回退读取失败时向调用者传播。 */
  boolean(index: number): boolean | undefined {
    const value = this.integer(index)
    return value === undefined ? undefined : value !== 0
  }
}

/** @throws 读取、解码或关闭游标失败时向调用者传播；不把失败当作空结果。 */
export function collectLocalRows<T>(rows: relationalStore.ResultSet, decode: (row: relationalStore.ResultSet) => T,
  verifyCount: boolean = false): T[] {
  const result: T[] = []
  try {
    while (rows.goToNextRow()) result.push(decode(rows))
    if (verifyCount && result.length !== rows.rowCount) throw new Error('incomplete_local_rows')
  } finally {
    rows.close()
  }
  return result
}

/** Shared SQL for replacing ordered owner snapshots. The owner defines each physical column and its key. */
export class LocalDataRows<T> {
  private readonly select: string
  private readonly orderBy: string
  private readonly upsert: string
  private readonly insertTarget: string
  private readonly orderedInsertPrefix: string
  private readonly valueSlots: string
  private readonly conflictClause: string
  private readonly columnCount: number
  private readonly selectKeys: string
  private readonly deleteKey: string
  private readonly deleteRows: string
  private readonly keyCount: number
  private readonly encode: (record: T) => LocalColumnValue[]
  private readonly decode: (row: relationalStore.ResultSet) => T

  constructor(table: string, keys: string[], fields: string[], order: string,
    encode: (record: T) => LocalColumnValue[], decode: (row: relationalStore.ResultSet) => T) {
    const columns = keys.concat(fields)
    this.keyCount = keys.length
    this.columnCount = columns.length
    this.select = 'SELECT ' + columns.join(', ') + ' FROM ' + table
    this.orderBy = ' ORDER BY ' + order
    this.selectKeys = 'SELECT ' + keys.map((key: string): string => 'CAST(' + key + ' AS TEXT)').join(', ') + ' FROM ' + table
    this.deleteKey = 'DELETE FROM ' + table + ' WHERE ' + keys.map((key: string): string => key + ' = ?').join(' AND ')
    this.deleteRows = 'DELETE FROM ' + table
    const assignments = fields.map((field: string): string => field + '=excluded.' + field).join(', ')
    const changed = fields.map((field: string): string => field + ' IS NOT excluded.' + field).join(' OR ')
    this.insertTarget = 'INSERT INTO ' + table + ' (' + columns.join(', ') + ') '
    this.orderedInsertPrefix = 'INSERT INTO ' + table + ' (rowid, ' + columns.join(', ') + ') VALUES '
    this.valueSlots = '(' + columns.map((): string => '?').join(', ') + ')'
    this.conflictClause = ' ON CONFLICT(' + keys.join(', ') + ') ' +
      (fields.length === 0 ? 'DO NOTHING' : 'DO UPDATE SET ' + assignments + ' WHERE ' + changed)
    this.upsert = this.insertTarget + 'VALUES ' + this.valueSlots + this.conflictClause
    this.encode = encode
    this.decode = decode
  }

  /** @throws 查询及游标读取失败时向调用者传播。 */
  read(store: LocalDataReader, filter?: string, args?: LocalColumnValue[]): T[] {
    const where = filter === undefined ? '' : ' WHERE ' + filter
    return collectLocalRows(store.querySqlSync(this.select + where + this.orderBy, args), this.decode)
  }

  /** Check bounded lookups before recording negative results. Also check
   * complete outbox snapshots before they can replace the durable queue.
   * Asking for rowCount on unbounded scans can itself cause an extra pass.
   * @throws 查询、读取或游标完整性检查失败时向调用者传播。 */
  readComplete(store: LocalDataReader, filter?: string, args?: LocalColumnValue[]): T[] {
    const where = filter === undefined ? '' : ' WHERE ' + filter
    return collectLocalRows(store.querySqlSync(this.select + where + this.orderBy, args), this.decode, true)
  }

  /** @throws 查询及游标读取失败时使调用方的 Promise 失败。 */
  async readAsync(store: relationalStore.RdbStore, filter?: string, args?: LocalColumnValue[]): Promise<T[]> {
    const where = filter === undefined ? '' : ' WHERE ' + filter
    const rows = await store.querySql(this.select + where + this.orderBy, args)
    return collectLocalRows(rows, this.decode)
  }

  /** A scheduler consumes the first eligible row in live storage order.
   * @throws 查询、筛选或关闭游标失败时向调用者传播。 */
  find(store: relationalStore.RdbStore, filter: string, args: LocalColumnValue[],
    predicate: (row: T) => boolean): T | undefined {
    const rows = store.querySqlSync(this.select + ' WHERE ' + filter + this.orderBy, args)
    try {
      while (rows.goToNextRow()) {
        const row = this.decode(rows)
        if (predicate(row)) return row
      }
      return undefined
    } finally {
      rows.close()
    }
  }

  /** @throws 编码或写入失败时向调用者传播。 */
  put(store: relationalStore.RdbStore, record: T): void {
    store.executeSync(this.upsert, this.encode(record))
  }

  /** Use the same complete column list and change predicate for a bound SELECT.
   * @throws 任何一行写入失败时由所属事务整体回滚。 */
  putFromSelect(store: relationalStore.RdbStore, select: string, args: LocalColumnValue[]): void {
    store.executeSync(this.insertTarget + select + this.conflictClause, args)
  }

  /** Upsert only the given rows; callers that already know the affected scope avoid replacing an owner snapshot.
   * @throws 编码或批量写入失败时向调用者传播。 */
  putMany(store: relationalStore.RdbStore, records: T[], trailingNulls: number = 0): void {
    // A large chapter receipt often has no positions. Keep explicit NULLs
    // in the upsert so clearing an old page still writes every column.
    const bound = this.columnCount - trailingNulls
    if (bound < this.keyCount || bound > this.columnCount) throw new Error('invalid_local_column_count')
    const maxRows = Math.floor(900 / bound)
    const slots = trailingNulls === 0 ? this.valueSlots :
      '(' + '?, '.repeat(bound) + 'NULL, '.repeat(trailingNulls - 1) + 'NULL)'
    for (let start = 0; start < records.length; start += maxRows) {
      const batch = records.slice(start, start + maxRows)
      const args: LocalColumnValue[] = []
      for (const record of batch) {
        const values = this.encode(record)
        if (trailingNulls > 0) {
          for (let i = bound; i < values.length; i++) {
            if (values[i] !== null) throw new Error('unexpected_local_column')
          }
          args.push(...values.slice(0, bound))
        } else {
          args.push(...values)
        }
      }
      store.executeSync(this.batchStatement(batch.length, false, slots), args)
    }
  }

  /** @throws 删除失败时向调用者传播。 */
  remove(store: relationalStore.RdbStore, key: LocalColumnValue[]): void {
    store.executeSync(this.deleteKey, key)
  }

  /** Delete rows inside one owner scope without reading the previous key set.
   * @throws 删除失败时向调用者传播。 */
  removeByColumn(store: relationalStore.RdbStore, scopeColumn: string, scope: string,
    filter: string, args: LocalColumnValue[]): void {
    const predicate = ' WHERE ' + scopeColumn + ' = ?' + (filter.length > 0 ? ' AND ' + filter : '')
    const values: LocalColumnValue[] = [scope]
    values.push(...args)
    store.executeSync(this.deleteRows + predicate, values)
  }

  /** @throws 编码或事务写入失败时向事务所有者传播。 */
  async importRows(transaction: relationalStore.Transaction, records: T[], rowIds?: number[]): Promise<void> {
    const maxRows = Math.floor(900 / (this.columnCount + (rowIds === undefined ? 0 : 1)))
    for (let start = 0; start < records.length; start += maxRows) {
      const batch = records.slice(start, start + maxRows)
      const args: LocalColumnValue[] = []
      for (let index = 0; index < batch.length; index++) {
        if (rowIds !== undefined) args.push(rowIds[start + index])
        args.push(...this.encode(batch[index]))
      }
      await transaction.execute(this.batchStatement(batch.length, rowIds !== undefined), args)
    }
  }

  /** @throws 查询、编码或事务写入失败时向事务所有者传播。 */
  async replaceWorkRows(transaction: relationalStore.Transaction, records: T[], comicId: string,
    column: string = 'comic_id', filter?: string): Promise<void> {
    const predicate = ' WHERE ' + column + ' = ?' + (filter === undefined ? '' : ' AND ' + filter)
    if (records.length === 0) {
      await transaction.execute(this.deleteRows + predicate, [comicId])
      return
    }
    const rows = await transaction.querySql(this.selectKeys + predicate, [comicId])
    const previous = this.previousKeys(rows)
    await this.importRows(transaction, records)
    for (const record of records) previous.delete(this.encodedKey(this.encode(record)))
    for (const key of previous.values()) await transaction.execute(this.deleteKey, key)
  }

  /** @throws 查询、编码或写入失败时向调用者传播。 */
  replace(store: relationalStore.RdbStore, records: T[], scopeColumn?: string, scope?: string): void {
    const predicate = scopeColumn === undefined ? '' : ' WHERE ' + scopeColumn + ' = ?'
    const scopeArgs: LocalColumnValue[] = scopeColumn === undefined ? [] : [scope ?? null]
    if (records.length === 0) {
      store.executeSync(this.deleteRows + predicate, scopeArgs)
      return
    }
    const previous = this.previousKeys(store.querySqlSync(this.selectKeys + predicate, scopeArgs))
    const maxRows = Math.floor(900 / this.columnCount)
    for (let start = 0; start < records.length; start += maxRows) {
      const batch = records.slice(start, start + maxRows)
      const args: LocalColumnValue[] = []
      for (const record of batch) {
        const values = this.encode(record)
        previous.delete(this.encodedKey(values))
        args.push(...values)
      }
      store.executeSync(this.batchStatement(batch.length), args)
    }
    for (const key of previous.values()) store.executeSync(this.deleteKey, key)
  }

  private encodedKey(values: LocalColumnValue[]): string {
    return JSON.stringify(values.slice(0, this.keyCount).map((value: LocalColumnValue): string => String(value)))
  }

  /** @throws 读取或关闭游标失败时向调用者传播。 */
  private previousKeys(keyRows: relationalStore.ResultSet): Map<string, string[]> {
    const keys = collectLocalRows(keyRows, (row: relationalStore.ResultSet): string[] => {
      const key: string[] = []
      for (let index = 0; index < this.keyCount; index++) key.push(row.getString(index))
      return key
    })
    const previous = new Map<string, string[]>()
    for (const key of keys) previous.set(JSON.stringify(key), key)
    return previous
  }

  private batchStatement(count: number, ordered: boolean = false, values: string = this.valueSlots): string {
    const inserts: string[] = []
    const slots = ordered ? '(?, ' + values.slice(1) : values
    for (let index = 0; index < count; index++) inserts.push(slots)
    return (ordered ? this.orderedInsertPrefix : this.insertTarget + 'VALUES ') + inserts.join(', ') + this.conflictClause
  }
}

interface LocalImageFields {
  integers: string[]
  nullable: string[]
  ratio?: string
  nullTailFrom?: string
}

/** Exact transient comparison for a synchronous commit. Include row identity,
 * all decoded fields and storage order. An unsupported value uses the regular
 * reader. Never treat decimal rounding as proof that a saved page is unchanged. */
export class LocalRowBlocks {
  readonly validTypes: string
  private readonly select: string
  private readonly grouping: string
  private readonly byRowId?: string

  constructor(table: string, columns: string[], fields: LocalImageFields, order: string = 'rowid') {
    const valid: string[] = []
    const values: string[] = [order]
    for (const name of columns) {
      if (name === fields.ratio) {
        const quoted = 'quote(' + name + ')'
        valid.push('(' + name + " IS NULL OR (typeof(" + name + ") = 'real' AND CAST(" + quoted + ' AS REAL) = ' + name + '))')
        values.push(quoted)
      } else {
        // Check the actual storage class once. A legacy value of any other
        // type still goes through the original logical comparison.
        const kind = fields.integers.includes(name) ? 'integer' : 'text'
        const type = 'typeof(' + name + ") = '" + kind + "'"
        valid.push(fields.nullable.includes(name) ? '(' + name + ' IS NULL OR ' + type + ')' : type)
        values.push(name)
      }
    }
    this.validTypes = valid.join(' AND ')
    const encoded = 'json_array(' + values.join(', ') + ')'
    const tail = fields.nullTailFrom === undefined ? -1 : columns.indexOf(fields.nullTailFrom)
    let row = 'CASE WHEN ' + this.validTypes + ' THEN ' + encoded + ' END'
    if (tail > 0) {
      // The short form is unambiguous by length. Do not trust has_position
      // alone: even an unused non-null field must participate in the proof.
      row = 'CASE WHEN ' + valid.slice(0, tail).join(' AND ') + ' THEN CASE WHEN coalesce(' +
        columns.slice(tail).join(', ') + ') IS NULL THEN json_array(' + values.slice(0, tail + 1).join(', ') +
        ') WHEN ' + valid.slice(tail).join(' AND ') + ' THEN ' + encoded + ' END END'
    }
    // Bound each result window. The merged chapter view can contain both
    // the shared and local row with the same storage_order.
    // A non-flattened inner query encodes each row once. Keep a literal null
    // for an oversized/unsupported row: group_concat skips SQL NULL entirely.
    const group = order + (order === 'rowid' ? ' / 64' : ' / 32')
    const aggregate = "SELECT '[' || group_concat(CASE WHEN length(CAST(encoded AS BLOB)) <= 8192 THEN encoded " +
      "ELSE 'null' END) || ']' FROM (SELECT "
    this.select = aggregate + group + ' AS block_id, ' + row + ' AS encoded FROM ' + table
    this.grouping = ') GROUP BY block_id ORDER BY block_id'
    if (order === 'rowid') {
      // Outbox tables have a unique rowid. Seek to each occupied range and
      // sort just the range numbers, never all the encoded payloads. Keep
      // the inclusive upper bound representable even at the largest rowid.
      // Negative legacy ids fall back to the complete logical comparison.
      this.byRowId = 'WITH RECURSIVE ranges(b) AS (' +
        'SELECT CASE WHEN min(rowid) < 0 THEN -1 ELSE min(rowid) / 64 END FROM ' + table +
        ' UNION ALL SELECT (SELECT min(rowid) / 64 FROM ' + table +
        ' WHERE rowid > b * 64 + 63) FROM ranges WHERE b >= 0) ' +
        "SELECT CASE WHEN b < 0 THEN '[null]' ELSE (" + aggregate + row + ' AS encoded FROM ' + table +
        ' WHERE rowid BETWEEN b * 64 AND b * 64 + 63 ORDER BY rowid LIMIT -1)) END ' +
        'FROM (SELECT b FROM ranges WHERE b IS NOT NULL ORDER BY b LIMIT -1)'
    }
  }

  /** @throws A partial result must not stand in for a complete queue. */
  appendTable(store: LocalDataReader, blocks: string[], large: boolean): boolean {
    if (!large || this.byRowId === undefined) return this.append(store, blocks)
    return this.appendQuery(store, blocks, this.byRowId)
  }

  /** @throws 短读、读取或关闭失败时中止复核，不用部分结果继续提交。 */
  append(store: LocalDataReader, blocks: string[], filter?: string, args?: LocalColumnValue[], limit?: number): boolean {
    const where = filter === undefined ? '' : ' WHERE ' + filter
    const tail = limit === undefined ? ' LIMIT -1' : ' LIMIT ?'
    return this.appendQuery(store, blocks, this.select + where + tail + this.grouping,
      limit === undefined ? args : (args ?? []).concat([limit]))
  }

  /** @throws 读取不完整或关闭失败时放弃本轮提交。 */
  private appendQuery(store: LocalDataReader, blocks: string[], query: string, args?: LocalColumnValue[]): boolean {
    let rows: relationalStore.ResultSet
    try {
      rows = store.querySqlSync(query, args)
    } catch (_error) {
      // A store without JSON aggregation still has the ordinary row reader.
      return false
    }
    const start = blocks.length
    try {
      while (rows.goToNextRow()) {
        const block = rows.getString(0)
        if (block.length === 0) throw new Error('incomplete_local_rows')
        blocks.push(block)
      }
      if (blocks.length - start !== rows.rowCount) throw new Error('incomplete_local_rows')
    } finally {
      rows.close()
    }
    blocks.push('') // Separate tables, including empty ones.
    return true
  }
}

/** @throws 后台快照块损坏时拒绝本轮草稿。 */
export function usableLocalImage(blocks?: string[], expectedRows?: number): boolean {
  if (blocks === undefined) return false
  let count = 0
  for (const block of blocks) {
    if (block.length === 0) continue
    const rows = JSON.parse(block) as (LocalColumnValue[] | null)[]
    if (!Array.isArray(rows) || rows.length === 0 ||
      rows.some((row: LocalColumnValue[] | null): boolean => !Array.isArray(row))) return false
    count += rows.length
  }
  return expectedRows === undefined || count === expectedRows
}
