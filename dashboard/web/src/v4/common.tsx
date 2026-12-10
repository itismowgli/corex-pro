import * as React from "react"

import { cn } from "@/lib/utils"
import type { Job, LedgerEvent, LedgerFinding, Metrics, Service, ServiceAction } from "@/lib/api"

/**
 * What every v4 place is handed. One object, built once in App.tsx, because
 * the handlers already live there and a place that defines its own copy of an
 * action is a second place for that action to be wrong.
 */
export type Ctx = {
  /** Navigate inside v4, as a path after `#v4/`, such as `services/immich`. */
  go: (path: string) => void
  services: Service[]
  metrics: Metrics | null
  findings: { data: LedgerFinding[] | null; error: string | null; at: number }
  events: LedgerEvent[] | null
  eventsError: string | null
  locked: boolean
  busy: string | null
  runService: (svc: Pick<Service, "name" | "label">, action: ServiceAction) => void
  runBox: (action: string) => void
  openLogs: (svc: Service) => void
  openJob: (id: string) => Promise<Job>
  agentOk: boolean
}

export type Tone = "ok" | "warn" | "bad" | "idle"

const DOT: Record<Tone, string> = {
  ok: "bg-ok",
  warn: "bg-warn",
  bad: "bg-destructive",
  idle: "bg-muted-foreground",
}

/** State is a small dot, not a coloured pill. The word beside it is for a screen reader too. */
export function Dot({ tone, label }: { tone: Tone; label?: string }) {
  return (
    <span
      className={cn("inline-block size-2 shrink-0 rounded-full", DOT[tone])}
      role={label ? "img" : undefined}
      aria-label={label}
      aria-hidden={label ? undefined : true}
    />
  )
}

/** Unix seconds as "4m ago". The absolute time goes in a title by the caller. */
export function since(unix: number, now = Date.now() / 1000): string {
  const s = Math.max(0, now - unix)
  if (s < 60) return "just now"
  if (s < 3600) return `${Math.floor(s / 60)}m ago`
  if (s < 86400) return `${Math.floor(s / 3600)}h ago`
  return `${Math.floor(s / 86400)}d ago`
}

export function clock(unix: number): string {
  return new Date(unix * 1000).toLocaleString()
}

/** The heading every v4 place opens with: the title, and its own controls on the right. */
export function PlaceHeader({ title, children }: { title: string; children?: React.ReactNode }) {
  return (
    <div className="flex min-w-0 flex-wrap items-center justify-between gap-x-4 gap-y-2">
      <h1 className="text-display min-w-0 truncate font-semibold tracking-tight">{title}</h1>
      {children && <div className="flex shrink-0 flex-wrap items-center gap-2">{children}</div>}
    </div>
  )
}

/** An empty list says what is true, never just nothing (rule 8). */
export function Empty({ children }: { children: React.ReactNode }) {
  return <p className="text-muted-foreground px-3 py-6 text-center text-body">{children}</p>
}
