export interface SyncCheckpointOutline {
  header: string;
  /** Byte offsets of encoded arrays and their complete row batches. */
  ranges: number[][];
}

export const checkpointOutline: (fd: number) => SyncCheckpointOutline | undefined;
export const readCheckpointRange: (fd: number, offset: number, size: number) => string | undefined;
