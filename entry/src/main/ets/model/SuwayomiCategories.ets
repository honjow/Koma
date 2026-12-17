import { AppStrings } from '../i18n/AppStrings'
import { SuwayomiClient } from '../remote/SuwayomiClient'
import { SuwayomiCategory } from '../remote/SuwayomiModels'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { CategorySnapshot, HostedCategories } from './HostedCategories'
import { serverCategoryNumber, serverShelfCategories, serverShelfCategory } from './SuwayomiShelf'

function snapshot(rows: SuwayomiCategory[]): CategorySnapshot {
  const counts = new Map<string, number>()
  for (const row of rows) {
    if (row.mangas && row.id > 0 && !row.isDefaultCategory) counts.set(serverShelfCategory(row.id), row.mangas.totalCount)
  }
  return { rows: serverShelfCategories(rows), counts }
}

export class SuwayomiCategories implements HostedCategories {
  private readonly client: SuwayomiClient
  private pendingName: string = ''

  constructor(client: SuwayomiClient) { this.client = client }

  preview(): CategorySnapshot | undefined {
    const rows = this.client.knownCategories
    return rows ? snapshot(rows) : undefined
  }

  async read(): Promise<CategorySnapshot> { return snapshot(await this.client.categories(true)) }

  // A dropped reply may have followed a committed write. Read the same account
  // before retrying; never issue a second create on the strength of a timeout.
  private async verified(change: () => Promise<void>,
    matches: (value: CategorySnapshot) => boolean, saving: boolean = false): Promise<CategorySnapshot> {
    let writeError: Error | undefined
    try {
      await change()
    } catch (error) {
      writeError = error as Error
    }
    let current: CategorySnapshot
    try {
      current = await this.read()
    } catch (error) {
      if (saving) throw new Error(AppStrings.get('suwayomi_category_unconfirmed'))
      throw error as Error
    }
    if (matches(current)) return current
    if (saving) {
      // A verified rejection cannot own a same-name category someone
      // else creates before the draft is submitted again.
      this.pendingName = ''
      throw new Error(AppStrings.get('library_category_save_failed'))
    }
    throw writeError ?? new PrivateLibraryRequestError('response')
  }

  async save(name: string, id: string): Promise<CategorySnapshot> {
    let current: CategorySnapshot
    try {
      current = await this.read()
    } catch (_error) {
      // The create/rename dialog can retry in place. It has no refresh
      // gesture, and a failed preflight must never issue a write.
      throw new Error(AppStrings.get('suwayomi_category_read_failed'))
    }
    const present = current.rows.find((row): boolean => row.name === name)
    if (present) {
      if (present.id === id || !id && this.pendingName === name) {
        this.pendingName = ''
        return current
      }
      throw new Error(AppStrings.get('library_category_error_name_duplicate'))
    }
    if (id && !current.rows.some((row): boolean => row.id === id)) {
      throw new Error(AppStrings.get('library_category_error_missing'))
    }
    this.pendingName = id ? '' : name
    const result = await this.verified(() => this.client.editCategory(name, id ? serverCategoryNumber(id) : undefined),
      (next: CategorySnapshot): boolean => next.rows.some((row): boolean => row.name === name && (!id || row.id === id)), true)
    this.pendingName = ''
    return result
  }

  async remove(id: string): Promise<CategorySnapshot> {
    const absent = (value: CategorySnapshot): boolean => !value.rows.some((row): boolean => row.id === id)
    const current = await this.read()
    if (absent(current)) return current
    return this.verified(() => this.client.deleteCategory(serverCategoryNumber(id)), absent)
  }

  async move(id: string, destination: string): Promise<CategorySnapshot> {
    const current = await this.read()
    const from = current.rows.findIndex((row): boolean => row.id === id)
    const to = current.rows.findIndex((row): boolean => row.id === destination)
    if (from < 0 || to < 0) throw new Error(AppStrings.get('library_category_error_missing'))
    // Suwayomi reserves position zero for the virtual default category.
    return this.verified(() => this.client.moveCategory(serverCategoryNumber(id), to + 1),
      (next: CategorySnapshot): boolean => next.rows[to]?.id === id)
  }
}
