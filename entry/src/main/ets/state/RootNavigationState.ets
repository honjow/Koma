@ObservedV2
export class RootNavigationState {
  @Trace visible: boolean = true
  // The mounted shelf observes tab activity without rebinding its render inputs.
  @Trace libraryTabActive: boolean = true
}
