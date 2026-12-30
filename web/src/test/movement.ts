const MOVING_PROPERTIES = ['transform', 'translate', 'scale', 'rotate', 'offsetDistance']

/**
 * The running animations that move `root` or anything in it, for a test that reduced motion
 * stops them. It covers CSS and script animations alike, and leaves out fades and color changes,
 * which reduced motion keeps.
 */
export function movements(root: Element): Animation[] {
  return root.getAnimations({ subtree: true }).filter((animation) => {
    const keyframes = (animation.effect as KeyframeEffect | null)?.getKeyframes() ?? []
    return keyframes.some((keyframe) => MOVING_PROPERTIES.some((name) => name in keyframe))
  })
}
