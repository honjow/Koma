import { hapTasks } from '@ohos/hvigor-ohos-plugin'
import { copyFileSync, existsSync, mkdirSync, readFileSync } from 'node:fs'
import { resolve } from 'node:path'

// The GitHub and in-app guides use the same checked-in Markdown. Generate the
// packaged copies before resource discovery, leaving identical files untouched.
const guidesDir = resolve(__dirname, '../docs')
const packagedGuides = resolve(__dirname, 'src/main/resources/rawfile/help')
mkdirSync(packagedGuides, { recursive: true })
for (const file of ['manga-translation-self-hosted.md', 'manga-translation-koharu.md']) {
  const source = resolve(guidesDir, file)
  const destination = resolve(packagedGuides, file)
  if (!existsSync(destination) || !readFileSync(source).equals(readFileSync(destination))) {
    copyFileSync(source, destination)
  }
}

export default {
  system: hapTasks,
  plugins: []
}
