import * as React from "react"

import { Button } from "@/components/ui/button"
import { bytes } from "@/lib/format"
import type { LedgerFinding } from "@/lib/api"
import { cn } from "@/lib/utils"
import { clock, Dot, Empty, PlaceHeader, since, type Ctx, type Tone } from "@/v4/common"
import { actionFor, serviceFor, sourceOf } from "@/v4/findings"
import { EventRow } from "@/v4/activity"

/**
 * Home: is the box fine, and if not, what do I press.
 *
 * The verdict, then the open findings, then four numbers with their limits,
 * then the last three things that happened. When nothing is open the page is
 * the verdict, the numbers and the activity, which is the "all fine" screen.
 */
export function Home({ ctx }: { ctx: Ctx }) {
  const findings = ctx.findings.data ?? []
  const [selected, setSelected] = React.useState<string | null>(null)
  const chosen = findings.find((f) => f.id === selected) ?? null
  const open = findings.length + (ctx.agentOk ? 0 : 1)

  // Newest first: the one that just started is the one to look at.
  const rows = [...findings].sort((a, b) => b.first_seen - a.first_seen)

  return (
    <div className="flex flex-col gap-6">
      <PlaceHeader title={open === 0 ? "All fine" : open === 1 ? "1 thing needs you" : `${open} things need you`} />

      <div className="grid gap-4 lg:grid-cols-5">
        <section aria-label="Open findings" className={cn("bg-card rounded-lg border", chosen ? "lg:col-span-3" : "lg:col-span-5")}>
          {!ctx.agentOk && (
            <div className="flex items-start gap-3 border-b px-3 py-2.5">
              <span className="pt-1.5"><Dot tone="bad" /></span>
              <div className="min-w-0 flex-1">
                <p className="text-body font-medium">The action agent is unreachable</p>
                <p className="text-muted-foreground text-small">
                  No button can work and no finding is being recorded. Check it with{" "}
                  <code className="text-foreground">sudo corex manage agent test</code>
                </p>
              </div>
            </div>
          )}
          {ctx.findings.error ? (
            <Empty>
              Findings are not available: {ctx.findings.error}. An agent older than this dashboard does not record them;
              reinstall it with <code className="text-foreground">sudo corex manage agent setup</code>
            </Empty>
          ) : rows.length === 0 ? (
            ctx.agentOk && (
              <Empty>
                No open findings{ctx.findings.at ? `, checked ${since(ctx.findings.at)}` : ""}
              </Empty>
            )
          ) : (
            <ul>
              {rows.map((f) => (
                <FindingRow key={f.id} f={f} ctx={ctx} selected={f.id === selected} onSelect={() => setSelected(f.id === selected ? null : f.id)} />
              ))}
            </ul>
          )}
        </section>

        {chosen && (
          <FindingPane f={chosen} all={findings} ctx={ctx} onClose={() => setSelected(null)} />
        )}
      </div>

      <Numbers ctx={ctx} />

      <section aria-label="Recent activity" className="flex flex-col gap-2">
        <div className="flex items-center justify-between">
          <h2 className="text-title font-medium">Recent activity</h2>
          <Button size="xs" variant="ghost" onClick={() => ctx.go("activity")}>
            All activity
          </Button>
        </div>
        <div className="bg-card rounded-lg border">
          {ctx.eventsError ? (
            <Empty>Activity is not available: {ctx.eventsError}</Empty>
          ) : (ctx.events ?? []).length === 0 ? (
            <Empty>Nothing recorded yet</Empty>
          ) : (
            <ul>
              {(ctx.events ?? []).slice(0, 3).map((e, i) => (
                <EventRow key={`${e.t}-${i}`} e={e} ctx={ctx} />
              ))}
            </ul>
          )}
        </div>
      </section>
    </div>
  )
}

function FindingRow({ f, ctx, selected, onSelect }: { f: LedgerFinding; ctx: Ctx; selected: boolean; onSelect: () => void }) {
  const action = actionFor(f, ctx)
  const svc = serviceFor(f, ctx.services)
  const working = !!svc && ctx.busy === svc.name
  return (
    <li className={cn("flex items-start gap-3 border-b px-3 py-2.5 last:border-0", selected && "bg-selected")}>
      <button
        type="button"
        onClick={onSelect}
        aria-expanded={selected}
        className="focus-visible:ring-ring flex min-w-0 flex-1 items-start gap-3 rounded-sm text-left focus-visible:ring-2 focus-visible:outline-none"
      >
        <span className="pt-1.5"><Dot tone={f.id.startsWith("thermal:cpu") || f.id.startsWith("smart:") ? "bad" : "warn"} /></span>
        <span className="min-w-0 flex-1">
          <span className="block text-body">{f.cause}</span>
          <span className="text-muted-foreground block text-small" title={clock(f.first_seen)}>
            {sourceOf(f)} · started {since(f.first_seen)}
          </span>
        </span>
      </button>
      {action && (
        <Button
          size="xs"
          variant="outline"
          title={f.action || undefined}
          disabled={(ctx.locked && action.label === "Repair") || working}
          onClick={action.run}
        >
          {working ? "Working" : action.label}
        </Button>
      )}
    </li>
  )
}

/**
 * The detail of one finding. Rule 4: another finding open at the same time
 * is shown beside it with its own source, and the page does not claim one
 * caused the other.
 */
function FindingPane({ f, all, ctx, onClose }: { f: LedgerFinding; all: LedgerFinding[]; ctx: Ctx; onClose: () => void }) {
  const near = all.filter((o) => o.id !== f.id && Math.abs(o.first_seen - f.first_seen) <= 600)
  const action = actionFor(f, ctx)
  return (
    <aside aria-label="Finding detail" className="bg-card flex flex-col gap-3 rounded-lg border p-3 lg:col-span-2">
      <div className="flex items-start justify-between gap-2">
        <h2 className="text-title font-medium">{f.cause}</h2>
        <Button size="xs" variant="ghost" onClick={onClose}>Close</Button>
      </div>
      <dl className="grid gap-x-3 sm:grid-cols-3 gap-y-1 text-body">
        <dt className="text-muted-foreground">Source</dt>
        <dd className="sm:col-span-2">{sourceOf(f)}</dd>
        <dt className="text-muted-foreground">Started</dt>
        <dd className="sm:col-span-2">{clock(f.first_seen)}</dd>
        <dt className="text-muted-foreground">Last seen</dt>
        <dd className="sm:col-span-2">{since(f.last_seen)}</dd>
        {f.action && (
          <>
            <dt className="text-muted-foreground">What helps</dt>
            <dd className="sm:col-span-2">{f.action}</dd>
          </>
        )}
      </dl>
      {near.length > 0 && (
        <div className="flex flex-col gap-1">
          <p className="text-muted-foreground text-small">Also opened within ten minutes</p>
          <ul className="flex flex-col gap-1">
            {near.map((o) => (
              <li key={o.id} className="text-body">
                {o.cause} <span className="text-muted-foreground text-small">({sourceOf(o)})</span>
              </li>
            ))}
          </ul>
        </div>
      )}
      {action && (
        <div>
          <Button size="sm" variant="outline" onClick={action.run}>{action.label}</Button>
        </div>
      )}
    </aside>
  )
}

/**
 * Four numbers, each with the limit it is read against (rule 1). Each one is
 * a link to the place that explains it.
 */
function Numbers({ ctx }: { ctx: Ctx }) {
  const m = ctx.metrics
  const temp = m?.cpu.temp_c ?? null
  const warnAt = m?.thermal.warn_c ?? 80
  const memTotal = m?.memory.total_mb ?? 0
  const memFree = memTotal - (m?.memory.used_mb ?? 0)
  // The data disk is the one that fills; on an install without one, the
  // system disk is all there is.
  const disks = m?.disks ?? []
  const data = disks.find((d) => d.path !== "/") ?? disks[0]
  const backup = m?.maintenance?.tasks.find((t) => t.name === "backup")

  const tiles: { label: string; value: string; limit: string; tone: Tone; to: string }[] = [
    {
      label: "CPU temperature",
      value: temp == null ? "-" : `${temp.toFixed(1)} C`,
      limit: `warns at ${warnAt} C`,
      tone: temp == null ? "idle" : temp >= (m?.thermal.shed_c ?? 85) ? "bad" : temp >= warnAt ? "warn" : "ok",
      to: "machine/live",
    },
    {
      label: "Memory available",
      value: memTotal ? bytes(memFree * 1048576) : "-",
      limit: memTotal ? `of ${bytes(memTotal * 1048576)}` : "not reported",
      tone: !memTotal ? "idle" : memFree / memTotal < 0.1 ? "bad" : memFree / memTotal < 0.2 ? "warn" : "ok",
      to: "machine/live",
    },
    {
      label: data ? `${data.label} free` : "Disk free",
      value: data ? bytes(data.free_b) : "-",
      limit: data ? `${data.pct}% used, warns at 90%` : "not reported",
      tone: !data ? "idle" : data.pct >= 90 ? "bad" : data.pct >= 80 ? "warn" : "ok",
      to: "machine/storage",
    },
    {
      label: "Last backup",
      value: !backup ? "not set up" : backup.last ? since(backup.last) : "never",
      limit: !backup ? "maintenance is not installed" : backup.state === "failed" ? `failed: ${backup.detail || "see Maintenance"}` : backup.last ? "finished cleanly" : `every ${backup.interval_h}h once enabled`,
      tone: !backup || !backup.last ? "warn" : backup.state === "failed" ? "bad" : Date.now() / 1000 - backup.last > 2 * 86400 ? "warn" : "ok",
      to: "settings/maintenance",
    },
  ]

  return (
    <section aria-label="The machine at a glance" className="grid grid-cols-2 gap-3 lg:grid-cols-4">
      {tiles.map((t) => (
        <button
          key={t.label}
          type="button"
          onClick={() => ctx.go(t.to)}
          className="bg-card hover:bg-muted/50 focus-visible:ring-ring flex flex-col gap-1 rounded-lg border p-3 text-left transition-colors duration-(--dur-fast) ease-(--ease) focus-visible:ring-2 focus-visible:outline-none"
        >
          <span className="text-muted-foreground flex items-center gap-1.5 text-small">
            <Dot tone={t.tone} />
            {t.label}
          </span>
          <span className="num text-title font-medium">{t.value}</span>
          <span className="text-muted-foreground text-small">{t.limit}</span>
        </button>
      ))}
    </section>
  )
}
