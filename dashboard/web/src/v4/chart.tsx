import * as React from "react"

import { cn } from "@/lib/utils"

/**
 * A time chart with a real y axis, dashed limit lines and a hover readout.
 *
 * The paths are drawn in a stretched viewBox and the labels are HTML on top,
 * so text is never distorted at any width. Bands shade the stretches where a
 * flag was set, such as the guardian lowering the CPU ceiling.
 */
export type ChartPoint = { t: number; v: number; band?: boolean }

const H = 100
const W = 1000

export function TimeChart({
  points,
  label,
  unit,
  limits = [],
  min: forceMin,
  max: forceMax,
  height = "h-40",
  format = (v) => v.toFixed(1),
  bandLabel,
}: {
  points: ChartPoint[]
  label: string
  unit: string
  limits?: { at: number; tone: "warn" | "bad"; name: string }[]
  min?: number
  max?: number
  height?: string
  format?: (v: number) => string
  bandLabel?: string
}) {
  const [hover, setHover] = React.useState<number | null>(null)
  if (points.length < 2) {
    return <p className="text-muted-foreground py-6 text-center text-small">{label}: not enough history yet</p>
  }
  const vs = points.map((p) => p.v)
  const all = [...vs, ...limits.map((l) => l.at)]
  const pad = (Math.max(...all) - Math.min(...all)) * 0.1 || 1
  const lo = forceMin ?? Math.floor(Math.min(...all) - pad)
  const hi = forceMax ?? Math.ceil(Math.max(...all) + pad)
  // Samples with no usable spread in time are drawn evenly instead.
  if (points[points.length - 1].t <= points[0].t) points = points.map((p, i) => ({ ...p, t: points[0].t + i }))
  const t0 = points[0].t
  const t1 = points[points.length - 1].t
  const x = (t: number) => ((t - t0) / (t1 - t0 || 1)) * W
  const y = (v: number) => H - ((v - lo) / (hi - lo || 1)) * H
  const line = points.map((p, i) => `${i ? "L" : "M"}${x(p.t).toFixed(1)},${y(p.v).toFixed(1)}`).join(" ")
  const bands: [number, number][] = []
  points.forEach((p, i) => {
    if (!p.band) return
    const end = points[Math.min(i + 1, points.length - 1)].t
    const last = bands[bands.length - 1]
    if (last && last[1] >= p.t) last[1] = end
    else bands.push([p.t, end])
  })
  const ticks = [hi, (hi + lo) / 2, lo]
  const cur = (hover == null ? undefined : points[hover]) ?? points[points.length - 1]
  const hhmm = (t: number) => new Date(t * 1000).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })

  return (
    <figure className="flex flex-col gap-1">
      <figcaption className="flex items-baseline justify-between gap-2 text-small">
        <span className="text-muted-foreground">{label}</span>
        <span className="num">
          {format(cur.v)} {unit}
          <span className="text-muted-foreground"> at {hhmm(cur.t)}</span>
          {cur.band && bandLabel && <span className="text-warn"> · {bandLabel}</span>}
        </span>
      </figcaption>
      <div className="flex gap-2">
        <div className="text-muted-foreground num flex flex-col justify-between text-micro" aria-hidden>
          {ticks.map((t, i) => (
            <span key={i}>{format(t)}</span>
          ))}
        </div>
        <div
          className={cn("relative min-w-0 flex-1 border-b border-l", height)}
          onMouseMove={(e) => {
            const r = e.currentTarget.getBoundingClientRect()
            const at = t0 + ((e.clientX - r.left) / r.width) * (t1 - t0)
            let best = 0
            points.forEach((p, i) => {
              if (Math.abs(p.t - at) < Math.abs(points[best].t - at)) best = i
            })
            setHover(best)
          }}
          onMouseLeave={() => setHover(null)}
        >
          <svg viewBox={`0 0 ${W} ${H}`} preserveAspectRatio="none" className="absolute inset-0 size-full" role="img" aria-label={`${label}, last two hours`}>
            {bands.map(([a, b], i) => (
              <rect key={i} x={x(a)} y={0} width={Math.max(2, x(b) - x(a))} height={H} style={{ fill: "var(--warn)", opacity: 0.15 }} />
            ))}
            {limits.map((l) => (
              <line
                key={l.name}
                x1={0}
                x2={W}
                y1={y(l.at)}
                y2={y(l.at)}
                strokeDasharray="6 4"
                vectorEffect="non-scaling-stroke"
                style={{ stroke: l.tone === "bad" ? "var(--destructive)" : "var(--warn)" }}
              />
            ))}
            <path d={line} fill="none" strokeWidth="1.5" vectorEffect="non-scaling-stroke" strokeLinejoin="round" style={{ stroke: "var(--foreground)" }} />
            {hover != null && (
              <line x1={x(cur.t)} x2={x(cur.t)} y1={0} y2={H} vectorEffect="non-scaling-stroke" style={{ stroke: "var(--muted-foreground)" }} />
            )}
          </svg>
          {limits.map((l) => (
            <span
              key={l.name}
              className={cn("absolute right-1 -translate-y-full text-micro", l.tone === "bad" ? "text-destructive" : "text-warn")}
              style={{ top: `${(y(l.at) / H) * 100}%` }}
            >
              {l.name}
            </span>
          ))}
        </div>
      </div>
      <div className="text-muted-foreground num flex justify-between pl-8 text-micro" aria-hidden>
        <span>{hhmm(t0)}</span>
        <span>{hhmm((t0 + t1) / 2)}</span>
        <span>{hhmm(t1)}</span>
      </div>
    </figure>
  )
}
