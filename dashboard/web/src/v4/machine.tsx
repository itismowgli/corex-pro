import type * as React from "react"
import { Button } from "@/components/ui/button"
import { Meter } from "@/components/ui/spark"
import type { State } from "@/lib/api"
import { bytes, duration } from "@/lib/format"
import { Dot, Empty, type Ctx, type Tone } from "@/v4/common"
import { TimeChart } from "@/v4/chart"

/**
 * Machine, now: two hours of temperature with the load under it on the same
 * time axis, the disks with their warning levels, and short fact lists. The
 * deeper classic views (health report, storage map, network and
 * system) stay as the other tabs of this place; power lives in Settings.
 */
export function MachineNow({ ctx, state }: { ctx: Ctx; state: State | null }) {
  const m = ctx.metrics
  if (!m) return <Empty>The machine has not reported yet. It answers within a minute of the agent starting.</Empty>

  const warn = m.thermal.warn_c ?? 80
  const shed = m.thermal.shed_c ?? 85
  const pts = m.series
    .map((s) => ({ t: Date.parse(s.t) / 1000, s }))
    .filter((p) => Number.isFinite(p.t))
  const cores = m.cpu.cores || 1
  const memTotal = m.memory.total_mb ?? 0
  const memUsed = m.memory.used_mb ?? 0
  const io = m.io_guard?.status

  const facts: { title: string; rows: [string, React.ReactNode, Tone?][] }[] = [
    {
      title: "Memory and load",
      rows: [
        ["Memory", memTotal ? `${bytes(memUsed * 1048576)} of ${bytes(memTotal * 1048576)}` : "not reported", !memTotal ? "idle" : memUsed / memTotal > 0.9 ? "bad" : memUsed / memTotal > 0.8 ? "warn" : "ok"],
        ["Swap", m.memory.swap_total_mb ? `${m.memory.swap_used_mb ?? 0} of ${m.memory.swap_total_mb} MB` : "none"],
        ["Load", `${m.cpu.load.map((l) => l.toFixed(2)).join(" / ")} on ${cores} cores`, m.cpu.load[0] > cores ? "warn" : "ok"],
        ["Up for", m.uptime_s == null ? "not reported" : duration(m.uptime_s)],
      ],
    },
    {
      title: "Hardware",
      rows: [
        ...m.smart.map((d): [string, React.ReactNode, Tone] => [`SMART ${d.device}`, d.status, /pass|ok/i.test(d.status) ? "ok" : /not reported|unknown|unavailable/i.test(d.status) ? "idle" : "bad"]),
        ...(m.smart.length ? [] : [["SMART", "smartmontools is not installed", "warn"] as [string, React.ReactNode, Tone]]),
        ["Stuck-disk guard", !m.io_guard?.installed ? "not installed" : !io ? "not running" : `${io.state}, ${io.enabled ? `${io.action} after ${io.stall_sec}s` : "off"}`, !io ? "warn" : io.state === "ok" ? "ok" : io.state === "disabled" ? "idle" : "bad"],
        ["Thermal guardian", m.thermal.enabled ? `sheds at ${shed} C${m.thermal.shed.length ? `, holding ${m.thermal.shed.join(", ")}` : ""}` : "off", !m.thermal.enabled ? "warn" : m.thermal.shed.length ? "warn" : "ok"],
        ...m.wol.map((w): [string, React.ReactNode, Tone] => [`Wake-on-LAN ${w.interface}`, !w.supported ? "not supported" : w.enabled ? "armed" : "off", w.enabled ? "ok" : "idle"]),
      ],
    },
    {
      title: "Network",
      rows: [
        ["Address", state?.server_ip || "not reported"],
        ["Domain", state?.domain || "local only"],
        ["Host", state ? `${state.hostname}, kernel ${state.kernel}` : "not reported"],
        ["Docker", state?.docker || "not reported"],
      ],
    },
  ]

  return (
    <div className="flex flex-col gap-6">
      <section aria-label="Temperature and load" className="bg-card flex flex-col gap-4 rounded-lg border p-3">
        <TimeChart
          label="CPU temperature"
          unit="C"
          points={pts.map((p) => ({ t: p.t, v: p.s.temp, band: p.s.throttled }))}
          limits={[
            { at: warn, tone: "warn", name: `warns ${warn} C` },
            { at: shed, tone: "bad", name: `sheds ${shed} C` },
          ]}
          bandLabel="CPU ceiling lowered"
        />
        <TimeChart
          label="Load per core"
          unit=""
          height="h-20"
          min={0}
          format={(v) => v.toFixed(2)}
          points={pts.map((p) => ({ t: p.t, v: p.s.load / cores }))}
          limits={[{ at: 1, tone: "warn", name: "every core busy" }]}
        />
      </section>

      <section aria-label="Disks" className="flex flex-col gap-2">
        <div className="flex items-center justify-between gap-2">
          <h2 className="text-title font-medium">Disks</h2>
          <Button size="xs" variant="outline" disabled={ctx.locked} onClick={() => ctx.runBox("cleanup-preview")}>
            Preview cleanup
          </Button>
        </div>
        <div className="bg-card flex flex-col gap-3 rounded-lg border p-3">
          {m.disks.length === 0 ? (
            <Empty>No disk reported.</Empty>
          ) : (
            m.disks.map((d) => (
              <Meter
                key={d.path}
                value={d.used_b}
                max={d.total_b}
                caption={
                  <>
                    {d.label} <span className="text-muted-foreground font-mono">{d.path}</span>
                  </>
                }
                right={`${bytes(d.used_b)} of ${bytes(d.total_b)}, ${bytes(d.free_b)} free`}
              />
            ))
          )}
          {m.purgeable && (
            <p className="text-muted-foreground text-small">
              A cleanup can take {bytes(m.purgeable.total_b)} now in unused images and build cache
              {m.purgeable.held_b > 0 && `, and ${bytes(m.purgeable.held_b)} more once it is old enough`}. It runs on its own
              when a disk passes its warning level.
            </p>
          )}
        </div>
      </section>

      <div className="grid gap-4 lg:grid-cols-3">
        {facts.map((f) => (
          <section key={f.title} aria-label={f.title} className="flex flex-col gap-2">
            <h2 className="text-title font-medium">{f.title}</h2>
            <dl className="bg-card divide-y rounded-lg border">
              {f.rows.map(([k, v, tone]) => (
                <div key={k} className="flex items-baseline justify-between gap-3 px-3 py-2 text-body">
                  <dt className="text-muted-foreground flex items-center gap-1.5">
                    {tone && <Dot tone={tone} />}
                    {k}
                  </dt>
                  <dd className="num min-w-0 truncate text-right">{v}</dd>
                </div>
              ))}
            </dl>
          </section>
        ))}
      </div>
    </div>
  )
}
