import * as React from "react"

import { Button } from "@/components/ui/button"
import { Segmented } from "@/components/ui/segmented"
import { bytes } from "@/lib/format"
import type { CatalogueEntry, ContainerRow, Service, ServiceUpdate } from "@/lib/api"
import { cn } from "@/lib/utils"
import { api } from "@/lib/api"
import { usePoll } from "@/lib/use-poll"
import { Dot, Empty, PlaceHeader, type Ctx, type Tone } from "@/v4/common"
import { TimeChart } from "@/v4/chart"
import { EventRow } from "@/v4/activity"

type Filter = "all" | "needs" | "update" | "sleeping" | "off" | "absent"

const HAS_UPDATE = new Set(["update", "stale-tag", "newer-release"])

function toneOf(s: Service): Tone {
  if (!s.enabled) return "idle"
  if (s.status === "HEALTHY") return "ok"
  if (s.status === "SLEEPING") return "idle"
  return "bad"
}

/** The same words the classic Services page uses, so a fact has one name. */
function stateWord(s: Service): string {
  if (!s.enabled) return "Switched off"
  if (s.status === "HEALTHY") return "Running"
  if (s.status === "SLEEPING") return "Sleeping"
  return "Not answering"
}

function needsYou(s: Service, cs: ContainerRow[]): boolean {
  return (s.enabled && s.status !== "HEALTHY" && s.status !== "SLEEPING") || cs.some((c) => c.oom_killed || c.restarts > 0)
}

/** "Up 2 days" from docker, as "2 days". A stopped container has no uptime. */
function uptime(cs: ContainerRow[]): string {
  const up = cs.find((c) => /^Up /.test(c.since))
  return up ? up.since.replace(/^Up /, "").replace(/ \(.*\)$/, "") : "-"
}

/**
 * Services: one dense list, a filter, a search, and a pane for the one you
 * picked. The filters replace three classic sections: Has update is the
 * Updates list and Not installed is the Catalogue.
 */
export function Services({
  ctx,
  selected,
  containers,
  catalogue,
  updates,
  tabs,
}: {
  ctx: Ctx
  selected: string | null
  tabs?: React.ReactNode
  containers: ContainerRow[]
  catalogue: CatalogueEntry[]
  updates: Record<string, ServiceUpdate>
}) {
  const [filter, setFilter] = React.useState<Filter>("all")
  const [query, setQuery] = React.useState("")
  const search = React.useRef<HTMLInputElement>(null)
  const byService = React.useMemo(() => {
    const m: Record<string, ContainerRow[]> = {}
    for (const c of containers) (m[c.service] ??= []).push(c)
    return m
  }, [containers])

  const cs = (s: Service) => byService[s.name] ?? []
  const match = (s: { name: string; label: string }) =>
    !query || `${s.name} ${s.label}`.toLowerCase().includes(query.toLowerCase())
  const pass: Record<Exclude<Filter, "absent">, (s: Service) => boolean> = {
    all: () => true,
    needs: (s) => needsYou(s, cs(s)),
    update: (s) => HAS_UPDATE.has(updates[s.name]?.state ?? ""),
    sleeping: (s) => s.enabled && s.status === "SLEEPING",
    off: (s) => !s.enabled,
  }
  const absent = catalogue.filter((c) => !c.installed)
  const rows = filter === "absent" ? [] : ctx.services.filter((s) => pass[filter](s) && match(s))
  const count = (f: Exclude<Filter, "absent">) => ctx.services.filter(pass[f]).length
  const chosen = ctx.services.find((s) => s.name === selected) ?? null
  const lastChange = (name: string) =>
    (ctx.events ?? []).find((e) => e.kind === "job" && e.subject === name)

  // J and K move, Enter opens, R restarts, slash searches. Ignored while
  // typing, so a search for "jellyfin" does not walk the list.
  React.useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const t = e.target as HTMLElement | null
      if (e.metaKey || e.ctrlKey || e.altKey || t?.closest("input, textarea, select, [role=dialog]")) return
      if (e.key === "/") {
        e.preventDefault()
        search.current?.focus()
        return
      }
      if (!rows.length) return
      const i = rows.findIndex((s) => s.name === selected)
      if (e.key === "j" || e.key === "k") {
        const next = rows[Math.min(rows.length - 1, Math.max(0, i + (e.key === "j" ? 1 : -1)))]
        ctx.go(`services/${next.name}`)
        document.getElementById(`svc-${next.name}`)?.focus()
      } else if (e.key === "r" && chosen?.enabled && !ctx.locked) {
        ctx.runService(chosen, "restart")
      } else if (e.key === "Escape" && chosen) {
        ctx.go("services")
      }
    }
    window.addEventListener("keydown", onKey)
    return () => window.removeEventListener("keydown", onKey)
  }, [rows, selected, chosen, ctx])

  return (
    <div className="flex flex-col gap-4">
      <PlaceHeader title="Services">
        <input
          ref={search}
          type="search"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder="Search  /"
          aria-label="Search services"
          className="border-input bg-background focus-visible:ring-ring h-8 w-48 rounded-md border px-2 text-body focus-visible:ring-2 focus-visible:outline-none"
        />
      </PlaceHeader>
      {tabs}

      <Segmented
        label="Which services"
        value={filter}
        onChange={setFilter}
        options={[
          { value: "all", label: "All", count: ctx.services.length },
          { value: "needs", label: "Needs you", count: count("needs") },
          { value: "update", label: "Has update", count: count("update") },
          { value: "sleeping", label: "Sleeping", count: count("sleeping") },
          { value: "off", label: "Off", count: count("off") },
          { value: "absent", label: "Not installed", count: absent.length },
        ]}
      />

      <div className="grid gap-4 lg:grid-cols-5">
        <div className={cn("bg-card min-w-0 rounded-lg border", chosen ? "lg:col-span-3" : "lg:col-span-5")}>
          {filter === "absent" ? (
            <NotInstalled entries={absent.filter(match)} ctx={ctx} />
          ) : rows.length === 0 ? (
            <Empty>{ctx.services.length ? "No service matches" : "No services reported yet"}</Empty>
          ) : (
            <table className="w-full text-body">
              <thead className="text-muted-foreground text-micro">
                <tr className="border-b">
                  <th scope="col" className="px-3 py-1.5 text-left font-medium">Service</th>
                  <th scope="col" className="hidden px-2 py-1.5 text-left font-medium sm:table-cell">Version</th>
                  <th scope="col" className="hidden px-2 py-1.5 text-right font-medium md:table-cell">CPU</th>
                  <th scope="col" className="hidden px-2 py-1.5 text-right font-medium md:table-cell">Memory</th>
                  <th scope="col" className="hidden px-2 py-1.5 text-left font-medium xl:table-cell">Up</th>
                  <th scope="col" className="hidden px-2 py-1.5 text-left font-medium xl:table-cell">Last change</th>
                  <th scope="col" className="px-3 py-1.5 text-right font-medium">State</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((s) => {
                  const c = cs(s)
                  const cpu = c.reduce((a, x) => a + (x.cpu_percent || 0), 0)
                  const mem = c.reduce((a, x) => a + (x.mem_bytes || 0), 0)
                  const u = updates[s.name]
                  const last = lastChange(s.name)
                  return (
                    <tr
                      key={s.name}
                      id={`svc-${s.name}`}
                      tabIndex={0}
                      aria-selected={s.name === selected}
                      onClick={() => ctx.go(s.name === selected ? "services" : `services/${s.name}`)}
                      onKeyDown={(e) => e.key === "Enter" && ctx.go(`services/${s.name}`)}
                      className={cn(
                        "hover:bg-muted/50 focus-visible:ring-ring h-8 cursor-pointer border-b last:border-0 focus-visible:ring-2 focus-visible:outline-none focus-visible:ring-inset",
                        s.name === selected && "bg-selected"
                      )}
                    >
                      <td className="px-3">
                        <span className="flex items-center gap-2">
                          <Dot tone={toneOf(s)} />
                          <span className="truncate">{s.label}</span>
                          {ctx.busy === s.name && <span className="text-muted-foreground text-small">working</span>}
                        </span>
                      </td>
                      <td className="text-muted-foreground hidden px-2 font-mono text-small sm:table-cell">
                        {s.version || "-"}
                        {HAS_UPDATE.has(u?.state ?? "") && (
                          <span className="text-warn ml-2 font-sans">{u?.state === "stale-tag" ? "Stale tag" : u?.state === "newer-release" ? "Newer release" : "Update"}</span>
                        )}
                      </td>
                      <td className="num hidden px-2 text-right md:table-cell">{c.length ? `${cpu.toFixed(1)}%` : "-"}</td>
                      <td className="num hidden px-2 text-right md:table-cell">{c.length ? bytes(mem) : "-"}</td>
                      <td className="text-muted-foreground hidden px-2 text-small xl:table-cell">{uptime(c)}</td>
                      <td className="text-muted-foreground hidden px-2 text-small xl:table-cell">
                        {last ? `${last.detail.split(" rc=")[0]} ${last.result === "failed" ? "failed" : ""}`.trim() : "-"}
                      </td>
                      <td className="text-muted-foreground px-3 text-right text-small">{stateWord(s)}</td>
                    </tr>
                  )
                })}
              </tbody>
            </table>
          )}
        </div>

        {chosen && (
          <ServicePane
            key={chosen.name}
            s={chosen}
            ctx={ctx}
            containers={cs(chosen)}
            entry={catalogue.find((c) => c.name === chosen.name)}
            update={updates[chosen.name]}
          />
        )}
      </div>
    </div>
  )
}

function NotInstalled({ entries, ctx }: { entries: CatalogueEntry[]; ctx: Ctx }) {
  if (!entries.length) return <Empty>Everything CoreX offers is installed</Empty>
  return (
    <ul>
      {entries.map((c) => (
        <li key={c.name} className="flex flex-wrap items-start gap-3 border-b px-3 py-2.5 last:border-0">
          <div className="min-w-0 flex-1">
            <p className="text-body font-medium">{c.label.split(" — ")[0]}</p>
            <p className="text-muted-foreground text-small">
              {c.description} About {c.ram_mb} MB of memory and {c.disk_gb} GB of disk
              {c.needs_domain ? ", and it needs a domain." : "."}
            </p>
          </div>
          <Button
            size="xs"
            variant="outline"
            disabled={ctx.locked || ctx.busy === c.name}
            title={`Runs sudo corex manage add ${c.name}`}
            onClick={() => ctx.runService(c, "add")}
          >
            {ctx.busy === c.name ? "Installing" : "Install"}
          </Button>
        </li>
      ))}
    </ul>
  )
}

type Tab = "overview" | "metrics" | "history"

function ServicePane({
  s,
  ctx,
  containers,
  entry,
  update,
}: {
  s: Service
  ctx: Ctx
  containers: ContainerRow[]
  entry?: CatalogueEntry
  update?: ServiceUpdate
}) {
  const [tab, setTab] = React.useState<Tab>("overview")
  const [confirmOff, setConfirmOff] = React.useState(false)
  const [confirmRemove, setConfirmRemove] = React.useState(false)
  // Below the list on a narrow screen, where a tap would otherwise open
  // something off screen and read as nothing happening.
  const pane = React.useRef<HTMLElement>(null)
  React.useEffect(() => {
    if (window.innerWidth < 1024) pane.current?.scrollIntoView?.({ block: "start" })
  }, [])
  const size = ctx.metrics?.service_sizes.find((x) => x.name === s.name)
  const history = (ctx.events ?? []).filter((e) => e.subject === s.name)
  const working = ctx.busy === s.name
  const off = !s.enabled

  return (
    <aside ref={pane} aria-label={`${s.label} detail`} className="bg-card flex min-w-0 flex-col gap-3 rounded-lg border p-3 lg:col-span-2">
      <div className="flex items-start justify-between gap-2">
        <div className="min-w-0">
          <h2 className="text-title flex items-center gap-2 font-medium">
            <Dot tone={toneOf(s)} label={stateWord(s)} />
            <span className="truncate">{s.label}</span>
          </h2>
          <p className="text-muted-foreground text-small">{stateWord(s)}{s.version ? ` · ${s.version}` : ""}</p>
        </div>
        <Button size="xs" variant="ghost" onClick={() => ctx.go("services")}>Close</Button>
      </div>

      <div className="flex flex-wrap gap-2">
        {!off && (
          <>
            <Button size="xs" variant="outline" disabled={ctx.locked} onClick={() => ctx.runService(s, "restart")}>Restart</Button>
            <Button size="xs" variant="outline" disabled={ctx.locked} onClick={() => ctx.runService(s, "repair")}>Repair</Button>
            {HAS_UPDATE.has(update?.state ?? "") && update?.state !== "newer-release" && (
              <Button size="xs" variant="outline" disabled={ctx.locked} onClick={() => ctx.runService(s, "update")}>Update</Button>
            )}
          </>
        )}
        <Button size="xs" variant="outline" onClick={() => ctx.openLogs(s)}>Logs</Button>
        {s.urls?.[0] && (
          <Button size="xs" variant="ghost" asChild>
            <a href={s.urls[0]} target="_blank" rel="noopener">Open</a>
          </Button>
        )}
        {off ? (
          <Button size="xs" variant="outline" disabled={ctx.locked} onClick={() => ctx.runService(s, "start")}>Switch on</Button>
        ) : confirmOff ? (
          <>
            <Button size="xs" variant="destructive" disabled={ctx.locked} onClick={() => { setConfirmOff(false); ctx.runService(s, "stop") }}>
              Switch off until I turn it on
            </Button>
            <Button size="xs" variant="ghost" onClick={() => setConfirmOff(false)}>Keep it on</Button>
          </>
        ) : (
          <Button size="xs" variant="ghost" disabled={ctx.locked} onClick={() => setConfirmOff(true)}>Switch off</Button>
        )}
        {confirmRemove ? (
          <>
            <Button size="xs" variant="destructive" disabled={ctx.locked} onClick={() => { setConfirmRemove(false); ctx.runService(s, "remove") }}>
              Remove, keep its data
            </Button>
            <Button size="xs" variant="ghost" onClick={() => setConfirmRemove(false)}>Keep it installed</Button>
          </>
        ) : (
          <Button size="xs" variant="ghost" disabled={ctx.locked} onClick={() => setConfirmRemove(true)}>Remove</Button>
        )}
      </div>
      {working && <p className="text-muted-foreground text-small">Working on it. The result appears at the top of the page.</p>}

      <Segmented
        size="sm"
        label="Detail"
        value={tab}
        onChange={setTab}
        options={[
          { value: "overview", label: "Overview" },
          { value: "metrics", label: "Metrics" },
          { value: "history", label: "History", count: history.length },
        ]}
      />

      {tab === "overview" ? (
        <div className="flex flex-col gap-3">
          <dl className="grid gap-x-3 sm:grid-cols-3 gap-y-1 text-body">
            {s.urls?.length ? (
              <>
                <dt className="text-muted-foreground">Address</dt>
                <dd className="sm:col-span-2 font-mono text-small break-all">{s.urls.join(", ")}</dd>
              </>
            ) : null}
            <dt className="text-muted-foreground">Image</dt>
            <dd className="sm:col-span-2">
              {s.version || "untagged"}
              {update?.note && <span className="text-muted-foreground block text-small">{update.note}</span>}
            </dd>
            {size && (
              <>
                <dt className="text-muted-foreground">Data</dt>
                <dd className="sm:col-span-2">{bytes(size.bytes)}</dd>
              </>
            )}
            {entry && (
              <>
                <dt className="text-muted-foreground">Expected</dt>
                <dd className="sm:col-span-2">About {entry.ram_mb} MB of memory, {entry.disk_gb} GB of disk</dd>
              </>
            )}
          </dl>
          {containers.length > 0 && (
            <table className="w-full text-small">
              <thead className="text-muted-foreground text-micro">
                <tr className="border-b">
                  <th scope="col" className="py-1 text-left font-medium">Container</th>
                  <th scope="col" className="py-1 text-left font-medium">State</th>
                  <th scope="col" className="py-1 text-right font-medium">Memory</th>
                  <th scope="col" className="py-1 text-right font-medium">Restarts</th>
                </tr>
              </thead>
              <tbody>
                {containers.map((c) => (
                  <tr key={c.name} className="border-b last:border-0">
                    <td className="py-1 font-mono">{c.name}</td>
                    <td className="py-1">
                      {c.status}{c.health ? `, ${c.health}` : ""}
                      {c.oom_killed && <span className="text-destructive"> killed for memory</span>}
                    </td>
                    <td className="num py-1 text-right">
                      {bytes(c.mem_bytes)}
                      {c.mem_limit > 0 && <span className="text-muted-foreground"> of {bytes(c.mem_limit)}</span>}
                    </td>
                    <td className={cn("num py-1 text-right", c.restarts > 0 && "text-warn")}>{c.restarts}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </div>
      ) : tab === "metrics" ? (
        <Metrics key={s.name} name={s.name} />
      ) : history.length === 0 ? (
        <Empty>Nothing recorded for {s.label} yet</Empty>
      ) : (
        <ul className="-mx-3">
          {history.map((e, i) => (
            <EventRow key={`${e.t}-${i}`} e={e} ctx={ctx} />
          ))}
        </ul>
      )}
    </aside>
  )
}

/** CPU and memory for the last two hours, summed over the service's containers. */
function Metrics({ name }: { name: string }) {
  const { data, error } = usePoll(() => api.serviceSeries(name), 60_000)
  if (error) return <Empty>Metrics are not available: {error}</Empty>
  if (!data) return <Empty>Loading</Empty>
  const pts = data.points
  if (pts.length < 2)
    return <Empty>Sampled every {data.every_s}s since the dashboard started. The chart appears after two samples.</Empty>
  return (
    <div className="flex flex-col gap-4">
      <TimeChart label="CPU" unit="%" min={0} height="h-28" points={pts.map((p) => ({ t: p.t, v: p.cpu_percent }))} />
      <TimeChart
        label="Memory"
        unit=""
        min={0}
        height="h-28"
        format={(v) => bytes(v)}
        points={pts.map((p) => ({ t: p.t, v: p.mem_bytes }))}
      />
    </div>
  )
}
