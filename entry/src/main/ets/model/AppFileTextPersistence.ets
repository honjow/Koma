import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { buffer } from '@kit.ArkTS'
import { fileIo as fs } from '@kit.CoreFileKit'

const TEXT_BLOCK_CHARS = 64 * 1024

// Preserve the exact concatenation, including a surrogate pair split across two
// input fragments. Both passes use the same boundaries without retaining blocks.
function visitTextBlocks(parts: string[], consume: (block: string) => void): void {
  const pending: string[] = []
  let size = 0
  for (const part of parts) {
    let start = 0
    while (start < part.length) {
      const end = Math.min(part.length, start + TEXT_BLOCK_CHARS - size)
      pending.push(part.slice(start, end))
      size += end - start
      start = end
      if (size < TEXT_BLOCK_CHARS) continue
      const block = pending.join('')
      pending.length = 0
      size = 0
      const last = block.charCodeAt(block.length - 1)
      if (last >= 0xd800 && last <= 0xdbff) {
        consume(block.slice(0, -1))
        pending.push(block.slice(-1))
        size = 1
      } else {
        consume(block)
      }
    }
  }
  if (size > 0) consume(pending.join(''))
}

/** Commit a complete same-directory sibling before replacing the live app document. */
export function writeAppTextFile(filePath: string, payload: string): void {
  writeAppTextParts(filePath, [payload])
}

/** Like writeAppTextFile, discard the sibling and propagate any write,
 * flush or verification failure to the owner of the transaction. */
export function writeAppTextParts(filePath: string, parts: string[]): void {
  const tempPath = `${filePath}.tmp`
  let file: fs.File | undefined = undefined
  try {
    file = fs.openSync(tempPath, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    const fd = file.fd
    const small = parts.length === 1 && parts[0].length <= TEXT_BLOCK_CHARS
    const lengths: number[] = []
    let largestBlock = 0
    if (small) {
      fs.writeSync(fd, parts[0], { encoding: 'utf-8' })
    } else {
      visitTextBlocks(parts, (block: string): void => {
        // Reads must follow UTF-8 byte counts, not UTF-16 code units.
        const bytes = fs.writeSync(fd, block, { encoding: 'utf-8' })
        if (bytes < block.length) throw new Error('Incomplete app file persistence write')
        largestBlock = Math.max(largestBlock, bytes)
        lengths.push(bytes)
      })
    }
    fs.fsyncSync(file.fd)
    fs.closeSync(file)
    file = undefined
    if (small) {
      if (fs.readTextSync(tempPath, { encoding: 'utf-8' }) !== parts[0]) {
        throw new Error('Incomplete app file persistence write')
      }
    } else {
      // Reuse one descriptor and one buffer even for thousands of blocks.
      file = fs.openSync(tempPath, fs.OpenMode.READ_ONLY)
      const reader = file.fd
      const bytes = new ArrayBuffer(largestBlock)
      let index = 0
      let offset = 0
      visitTextBlocks(parts, (block: string): void => {
        const length = lengths[index++]
        if (fs.readSync(reader, bytes, { length }) !== length ||
          buffer.from(bytes, 0, length).toString('utf-8') !== block) {
          throw new Error('Incomplete app file persistence write')
        }
        offset += length
      })
      fs.closeSync(file)
      file = undefined
      if (fs.statSync(tempPath).size !== offset) {
        throw new Error('Incomplete app file persistence write')
      }
    }
    fs.renameSync(tempPath, filePath)
  } catch (error) {
    DiagnosticLogger.exception('persistence', 'app_document_write_failed', error as Error)
    throw error as Error
  } finally {
    if (file !== undefined) {
      try {
        fs.closeSync(file)
      } catch (_error) {
      }
    }
    try {
      if (fs.accessSync(tempPath)) {
        fs.unlinkSync(tempPath)
      }
    } catch (_error) {
    }
  }
}
