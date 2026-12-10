import type { LedgerFinding, Service } from "@/lib/api"
import type { Ctx } from "@/v4/common"

/** Who reported a finding, in words. The id's prefix is the source. */
const SOURCE: Record<string, string> = {
  thermal: "Thermal guardian",
  kuma: "Uptime Kuma",
  smart: "SMART",
  dpkg: "Packages",
  disk: "Disk",
  watchdog: "Watchdog",
}

export function sourceOf(f: LedgerFinding): string {
  const src = f.id.split(":", 1)[0]
  return SOURCE[src] ?? src
}

export function subjectOf(f: LedgerFinding): string {
  return f.id.slice(f.id.indexOf(":") + 1)
}

/** A Kuma monitor is named by whoever set it up, so it is matched loosely to a service. */
export function serviceFor(f: LedgerFinding, services: Service[]): Service | undefined {
  if (!f.id.startsWith("kuma:")) return undefined
  const name = subjectOf(f).toLowerCase()
  return services.find((s) => s.label.toLowerCase() === name || s.name === name)
    ?? services.find((s) => name.startsWith(s.label.toLowerCase()) || name.startsWith(s.name))
}

export type FindingAction = { label: string; run: () => void }

/**
 * The one button a finding offers. It runs the same handler the rest of the
 * dashboard uses, or opens the place where the fix is, never a new code path.
 */
export function actionFor(f: LedgerFinding, ctx: Ctx): FindingAction | null {
  const src = f.id.split(":", 1)[0]
  if (src === "kuma") {
    const svc = serviceFor(f, ctx.services)
    if (svc) return { label: "Repair", run: () => ctx.runService(svc, "repair") }
    return { label: "Open services", run: () => ctx.go("services") }
  }
  if (src === "disk")
    return {
      label: "Preview cleanup",
      run: () => {
        ctx.go("machine/storage")
        ctx.runBox("cleanup-preview")
      },
    }
  if (src === "dpkg")
    return { label: "Copy command", run: () => void navigator.clipboard?.writeText("sudo dpkg --configure -a") }
  if (src === "thermal") return { label: "Open machine", run: () => ctx.go("machine/live") }
  if (src === "smart" || src === "watchdog") return { label: "Open health", run: () => ctx.go("machine/health") }
  return null
}
