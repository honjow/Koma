// TaskPool workers import these limits. Input, gzip expansion and encoded output are separate budgets.
export const SOURCE_REQUIRED_IMAGE_INPUT_MAX_BYTES: number = 128 * 1024 * 1024
export const SOURCE_REQUIRED_IMAGE_GZIP_MAX_BYTES: number = 128 * 1024 * 1024
export const SOURCE_REQUIRED_IMAGE_OUTPUT_MAX_BYTES: number = 128 * 1024 * 1024
export const SOURCE_REQUIRED_IMAGE_RGBA_MAX_BYTES: number = 256 * 1024 * 1024
