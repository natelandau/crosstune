/** Each line's share of the tile's width, uneven as a verse's lines are. */
const LINE_WIDTHS = [0.9, 0.7, 0.82, 0.55, 0.76]

/** Lines of text, drawn as bars, standing in for a verse on the lyrics tile. */
export function SampleLyricLines() {
  return (
    <div className="flex flex-col gap-[7px] px-1">
      {LINE_WIDTHS.map((width) => (
        <div
          key={width}
          className="h-1 rounded-full bg-(--border-strong)"
          style={{ width: `${width * 100}%` }}
        />
      ))}
    </div>
  )
}
