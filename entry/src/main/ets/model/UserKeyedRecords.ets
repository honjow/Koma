import { relationalStore } from '@kit.ArkData'

export type UserRecordValues = Map<string, string>

/** @throws 开启、执行、提交或回滚事务失败时向调用者传播。 */
export function writeUserRecords(store: relationalStore.RdbStore, write: () => void): void {
  store.beginTransaction()
  try {
    write()
    store.commit()
  } catch (error) {
    store.rollBack()
    throw error as Error
  }
}

/** Read the prior database format only while upgrading an already migrated domain. */
export class UserKeyedRecords {
  private readonly store: relationalStore.RdbStore
  private readonly domain: string
  private migrationCommitted: boolean = false

  constructor(store: relationalStore.RdbStore, domain: string) {
    this.store = store
    this.domain = domain
  }

  /** @throws 查询迁移标记或关闭游标失败时向调用者传播。 */
  isMigrated(): boolean {
    if (this.migrationCommitted) return true
    const rows = this.store.querySqlSync('SELECT name FROM local_data_migrations WHERE name = ?', [this.domain])
    try {
      this.migrationCommitted = rows.goToNextRow()
      return this.migrationCommitted
    } finally { rows.close() }
  }

  /** @throws 查询旧记录或关闭游标失败时向调用者传播，不将失败视为无记录。 */
  entries(): UserRecordValues | undefined {
    // Use one read snapshot. The collection row distinguishes a saved empty map from an absent legacy field.
    const rows = this.store.querySqlSync('SELECT r.record_key, r.value FROM user_record_collections c ' +
      'LEFT JOIN user_keyed_records r ON r.domain = c.domain WHERE c.domain = ? ORDER BY r.rowid', [this.domain])
    try {
      if (!rows.goToNextRow()) return undefined
      const result: UserRecordValues = new Map()
      do {
        if (!rows.isColumnNull(0)) result.set(rows.getString(0), rows.getString(1))
      } while (rows.goToNextRow())
      return result
    } finally { rows.close() }
  }

}
