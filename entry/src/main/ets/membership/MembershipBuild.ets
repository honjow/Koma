import BuildProfile from 'entry/BuildProfile'

// The public build has direct feature access. The switch controls the whole account and purchase surface.
export const MEMBERSHIP_ENABLED: boolean = BuildProfile.KOMA_MEMBERSHIP_ENABLED
export const MEMBERSHIP_API: string = BuildProfile.KOMA_MEMBERSHIP_API
export const MEMBERSHIP_DEBUG_BUILD: boolean = BuildProfile.DEBUG
