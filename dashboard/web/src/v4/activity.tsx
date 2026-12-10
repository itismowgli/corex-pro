import * as React from "react"

import { Segmented } from "@/components/ui/segmented"
import { Ansi } from "@/lib/ansi"
import { ago } from "@/lib/format"
import type { LedgerEvent } from "@/lib/api"
import { Dot, Empty, PlaceHeader, type Ctx, type Tone } from "@/v4/common"

type Who = "all" | "you" | "telegram" | "box"
type Kind = "all" | "failures" | "findings"

function whoOf(e: LedgerEvent): Exclude<Who, "all"> {
  if (e.actor === "telegram") return "telegram"
  if (e.actor === "system" || e.actor === "unknown") return "box"
  return "you"
}

function toneOf(e: LedgerEvent): Tone {
  if (e.result === "failed") return "bad"
  if (e.kind === "finding") return e.result === "opened" ? "warn" : "ok"
  if (e.result === "done" || e.result === "changed") return "ok"
  return "idle"
}

/** One event as a sentence: what happened to what, and who asked. */
function sentence(e: LedgerEvent): string {
  if (e.kind === "finding") return `${e.result === "opened" ? "Opened" : "Closed"}: ${e.detail || e.subject}`
  if (e.kind === "job") {
    const verb = e.detail.split(" rc=")[0]
    return `${verb}${e.subject ? " " + e.subject : ""} ${e.result === "failed" ? "failed" : "finished"}`
  }
  if (e.kind === "power") return `${e.subject} ${e.result}`
  if (e.kind === "settings") return `${e.subject} settings ${e.result}`
  return `${e.kind} ${e.subject} ${e.result}`.trim()
}

function actorWord(e: LedgerEvent): string {
  const w = whoOf(e)
  return w === "box" ? "the box" : w === "telegram" ? "Telegram" : e.actor === "cli" ? "the command line" : e.actor
}

/**
 * One row, shared by Home and Activity. A job row opens its full output, which
 * is the point of keeping it: a failed action is only useful with its reason.
 */
export function EventRow({ e, ctx }: { e: LedgerEvent; ctx: Ctx }) {
  const [out, setOut] = React.useState<string | null>(null)
  const canOpen = e.kind === "job" && !!e.ref
  const toggle = async () => {
    if (out !== null) return setOut(null)
    try {
      setOut((await ctx.openJob(e.ref!)).output || "(no output)")
    } catch (err) {
      setOut(err instanceof Error ? err.message : String(err))
    }
  }
  const body = (
    <>
      <span className="pt-1.5"><Dot tone={toneOf(e)} /></span>
      <span className="min-w-0 flex-1">
        <span className="block text-body">{sentence(e)}</span>
        <span className="text-muted-foreground block text-small" title={e.t}>
          {ago(e.t)} · by {actorWord(e)}
        </span>
      </span>
    </>
  )
  return (
    <li className="border-b last:border-0">
      {canOpen ? (
        <button
          type="button"
          onClick={() => void toggle()}
          aria-expanded={out !== null}
          className="hover:bg-muted/50 focus-visible:ring-ring flex w-full items-start gap-3 px-3 py-2.5 text-left focus-visible:ring-2 focus-visible:outline-none"
        >
          {body}
        </button>
      ) : (
        <div className="flex items-start gap-3 px-3 py-2.5">{body}</div>
      )}
      {out !== null && (
        <pre className="bg-muted/50 mx-3 mb-3 max-h-96 overflow-auto rounded-md p-2 font-mono text-small whitespace-pre-wrap">
          <Ansi text={out} />
        </pre>
      )}
    </li>
  )
}

/** Activity: one reverse timeline of what the box and its owner did. */
export function Activity({ ctx }: { ctx: Ctx }) {
  const [who, setWho] = React.useState<Who>("all")
  const [kind, setKind] = React.useState<Kind>("all")
  const all = ctx.events ?? []
  const shown = all.filter(
    (e) =>
      (who === "all" || whoOf(e) === who) &&
      (kind === "all" || (kind === "failures" ? e.result === "failed" : e.kind === "finding"))
  )
  return (
    <div className="flex flex-col gap-4">
      <PlaceHeader title="Activity" />
      <div className="flex flex-wrap gap-2">
        <Segmented
          label="Who started it"
          value={who}
          onChange={setWho}
          options={[
            { value: "all", label: "Everyone" },
            { value: "you", label: "People", count: all.filter((e) => whoOf(e) === "you").length },
            { value: "telegram", label: "Telegram", count: all.filter((e) => whoOf(e) === "telegram").length },
            { value: "box", label: "The box", count: all.filter((e) => whoOf(e) === "box").length },
          ]}
        />
        <Segmented
          label="Kind"
          value={kind}
          onChange={setKind}
          options={[
            { value: "all", label: "All" },
            { value: "failures", label: "Failures", count: all.filter((e) => e.result === "failed").length },
            { value: "findings", label: "Findings", count: all.filter((e) => e.kind === "finding").length },
          ]}
        />
      </div>
      <div className="bg-card rounded-lg border">
        {ctx.eventsError ? (
          <Empty>
            Activity is not available: {ctx.eventsError}. An agent older than this dashboard does not record it; reinstall it
            with <code className="text-foreground">sudo corex manage agent setup</code>
          </Empty>
        ) : shown.length === 0 ? (
          <Empty>{all.length ? "Nothing matches these filters" : "Nothing recorded yet"}</Empty>
        ) : (
          <ul>
            {shown.map((e, i) => (
              <EventRow key={`${e.t}-${i}`} e={e} ctx={ctx} />
            ))}
          </ul>
        )}
      </div>
      <p className="text-muted-foreground text-small">
        Scheduled maintenance runs are listed under Settings, Maintenance, and sign-ins under Settings, Account.
      </p>
    </div>
  )
}
