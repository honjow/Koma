interface ResumeLabel {
  text: string
  size: number
  color: ResourceColor
  lines?: number
  weight?: FontWeight
}

// Replace only the text that changed. The cover and its native slot stay mounted.
@Builder
export function resumeLabel($$: ResumeLabel) {
  ForEach([$$.text], (label: string) => {
    Text(label).fontSize($$.size).fontColor($$.color).fontWeight($$.weight ?? FontWeight.Normal)
      .maxLines($$.lines ?? 1).textOverflow({ overflow: TextOverflow.Ellipsis })
      .transition(TransitionEffect.OPACITY)
  }, (label: string): string => label)
}
