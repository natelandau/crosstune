import { embedSize, type Embed } from './embed'

/**
 * A provider's own player for one link, sized to the height its embed asks for, or, with
 * `fill`, to the box that holds it.
 */
export function EmbedFrame({
  embed,
  title,
  fill = false,
}: {
  embed: Embed
  title: string
  fill?: boolean
}) {
  if (embed.kind === 'audio') {
    return (
      <audio
        key={embed.src}
        controls
        autoPlay
        src={embed.src}
        title={title}
        aria-label={title}
        className={fill ? 'block size-full' : 'block w-full'}
      />
    )
  }
  const size = embedSize(embed)
  return (
    // A new src navigates the frame anyway; a fresh element also makes the frame take its
    // sandbox and allow flags before that navigation starts.
    <iframe
      key={embed.src}
      src={embed.src}
      title={title}
      allow={embed.allow}
      sandbox={embed.sandbox}
      height={fill ? undefined : size.heightPx}
      className={fill ? 'block size-full' : `block ${size.widthClass}`}
    />
  )
}
