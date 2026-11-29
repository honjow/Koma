// ZIP record layout shared by the source-package and sidecar readers. Each reader owns its own validation limits.
export const ZIP_END_SIGNATURE: number = 0x06054b50
export const ZIP_CENTRAL_HEADER_SIGNATURE: number = 0x02014b50
export const ZIP_END_MIN_BYTES: number = 22
export const ZIP_MAX_COMMENT_BYTES: number = 0xffff
export const ZIP_END_ENTRY_COUNT_OFFSET: number = 10
export const ZIP_END_CENTRAL_SIZE_OFFSET: number = 12
export const ZIP_END_CENTRAL_OFFSET: number = 16
export const ZIP_CENTRAL_FIXED_BYTES: number = 46
export const ZIP_CENTRAL_UNCOMPRESSED_SIZE_OFFSET: number = 24
export const ZIP_CENTRAL_NAME_LENGTH_OFFSET: number = 28
export const ZIP_CENTRAL_EXTRA_LENGTH_OFFSET: number = 30
export const ZIP_CENTRAL_COMMENT_LENGTH_OFFSET: number = 32
export const ZIP_CENTRAL_EXTERNAL_ATTRIBUTES_OFFSET: number = 38
