import { CachedCoverImage } from './CachedCoverImage'
import { ThemeConstants } from '../theme/ThemeConstants'
import { ComicSourceKind } from '../model/ComicModels'

@ComponentV2
export struct UpdateChapterCover {
  @Param uri: string = ''
  @Param runtimeId: string = ''
  @Param imageId: string = ''
  @Param path: string = ''
  @Param kind?: ComicSourceKind = undefined
  @Param serverId: string = ''
  @Param coverId: string = ''
  @Event onOpen: () => void = () => {}

  build() {
    Button({ type: ButtonType.Normal }) {
      CachedCoverImage({ uri: this.uri, sourceRuntimeId: this.runtimeId, sourceImageId: this.imageId,
        sourceMangaUrl: this.path, sourceKind: this.kind, remoteServerId: this.serverId })
        .width(44).height(60).borderRadius(ThemeConstants.RADIUS_COVER).clip(true)
    }.backgroundColor(Color.Transparent)
      .id(this.coverId)
      // Match the grouped card's 12vp cover inset on both axes: the group
      // supplies 4vp, and the native row prefix already supplies 8vp at left.
      .margin({ top: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
      .onClick((): void => { this.onOpen() })
  }
}
