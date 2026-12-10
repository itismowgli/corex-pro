import * as React from "react"
import {
  AlertTriangleIcon,
  ExternalLinkIcon,
  LogOutIcon,
  MenuIcon,
  MoonIcon,
  PlayIcon,
  RefreshCwIcon,
  RotateCwIcon,
  ScrollTextIcon,
  SearchIcon,
  SunIcon,
} from "lucide-react"

import { AccountTab } from "@/components/account-tab"
import { OverviewTab } from "@/components/overview-tab"
import { CatalogueTab } from "@/components/catalogue-tab"
import { UpdatesTab } from "@/components/updates-tab"
import { HealthTab } from "@/components/health-tab"
import { JobPanel } from "@/components/job-panel"
import { ConsumersDialog, type Consumer } from "@/components/consumers-dialog"
import { LoginScreen } from "@/components/login-screen"
import { LogsDialog } from "@/components/logs-dialog"
import { NetworkTab } from "@/components/network-tab"
import { ServicesTab } from "@/components/services-tab"
import { StorageTab } from "@/components/storage-tab"
import { MaintenanceTab, type ScheduleChange } from "@/components/maintenance-tab"
import { useStepup } from "@/components/stepup-dialog"
import { SystemTab } from "@/components/system-tab"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardContent } from "@/components/ui/card"
import { Sheet, SheetContent } from "@/components/ui/sheet"
import { SidebarBody } from "@/components/app-sidebar"
import { CommandPalette, usePaletteHotkey, type PaletteItem } from "@/components/command-palette"
import { PageHeader } from "@/components/page-header"
import { navItems, navLabel, V4_SUBVIEWS } from "@/lib/nav"
import { Segmented } from "@/components/ui/segmented"
import type { Ctx } from "@/v4/common"
import { PlaceHeader } from "@/v4/common"
import { Home } from "@/v4/home"
import { Services } from "@/v4/services"
import { Activity } from "@/v4/activity"
import { MachineNow } from "@/v4/machine"
import { PowerCard } from "@/components/power-card"
import { IoGuardCard } from "@/components/io-guard-card"
import {
  api,
  auth,
  UNAUTHENTICATED_EVENT,
  type Job,
  type MaintenanceTaskName,
  type Overview,
  type Me,
  type IoGuardSettings,
  type PowerMode,
  type RunAction,
  type Service,
  type ServiceAction,
  type Vitals,
} from "@/lib/api"
import { usePoll } from "@/lib/use-poll"
import { useStream } from "@/lib/use-stream"

// Actions whose full output is rendered by the tab that asked for them. The
// strip shows only the outcome for these, or the same report fills the screen
// twice.
const OUTPUT_HAS_A_HOME = [
  "health",
  "watchdog",
  "doctor",
  "network-check",
  "route-list",
  "update-all",
  "cleanup",
  "cleanup-preview",
  "backup",
  "timemachine",
  "os-upgrade",
]


// Dark by default, because this is looked at in a terminal-shaped context and
// the previous dashboard was dark only. The choice is remembered per browser.
//
// Both halves are guarded. Reading localStorage throws, not returns null, in a
// browser with site data blocked, and this read is in a useState initialiser:
// an exception there happens during the first render, so React unmounts the
// tree and the page goes completely blank with no visible cause. A remembered
// theme is not worth a blank dashboard.
function readTheme(): boolean {
  try {
    return localStorage.getItem("corex-theme") !== "light"
  } catch {
    return true
  }
}

function useTheme() {
  const [dark, setDark] = React.useState(readTheme)
  React.useEffect(() => {
    document.documentElement.classList.toggle("dark", dark)
    try {
      localStorage.setItem("corex-theme", dark ? "dark" : "light")
    } catch {
      // A browser with site data blocked still gets a working page.
    }
  }, [dark])
  return { dark, toggle: () => setDark((d) => !d) }
}

// The sidebar's collapsed state, remembered the same way and guarded the same
// way: a read that throws inside a useState initialiser blanks the page, and
// a remembered rail is not worth that.
function readCollapsed(): boolean {
  try {
    return localStorage.getItem("corex-sidebar") === "collapsed"
  } catch {
    return false
  }
}

function useSidebar() {
  const [collapsed, setCollapsed] = React.useState(readCollapsed)
  React.useEffect(() => {
    try {
      localStorage.setItem("corex-sidebar", collapsed ? "collapsed" : "open")
    } catch {
      // A browser with site data blocked still gets a working page.
    }
  }, [collapsed])
  return { collapsed, toggle: () => setCollapsed((c) => !c) }
}

/**
 * The gate.
 *
 * Nothing that talks to the box is mounted until /api/auth/me says there is a
 * session, which is what stops the whole dashboard polling six endpoints into
 * a wall of 401s behind the login form. It also means signing out unmounts
 * every panel rather than leaving stale service state on the screen.
 *
 * A login that is not configured yet is not an error: auth_enabled is false
 * until the first account exists, and until then Traefik basic auth is still
 * in front and the dashboard behaves exactly as it did before.
 */
/**
 * One service count in the header.
 *
 * These were three filled pills, which on a dark header are three bright
 * blocks competing with the readings on the page below them. The dot carries
 * the colour, the number carries the news, and the whole group is quiet until
 * something is actually down.
 */
function HeaderCount({ tone, n, word }: { tone: string; n: number; word: string }) {
  return (
    <span className="text-muted-foreground inline-flex items-center gap-1.5 text-small">
      <span className={`size-1.5 shrink-0 rounded-full ${tone}`} aria-hidden />
      <span className="num text-foreground font-mono">{n}</span>
      {word}
    </span>
  )
}

export default function App() {
  const { dark, toggle } = useTheme()
  const me = usePoll(auth.me, 5 * 60_000)

  // Any request can be the one that discovers the session has gone: it can
  // expire mid-poll, and a password change from SSH revokes it outright.
  // Depends on refresh, not on the poll object: usePoll returns a fresh
  // object every render, so listing it here would tear down and re-add the
  // listener on every state change in the app.
  const refreshMe = me.refresh
  React.useEffect(() => {
    const onGone = () => void refreshMe()
    window.addEventListener(UNAUTHENTICATED_EVENT, onGone)
    return () => window.removeEventListener(UNAUTHENTICATED_EVENT, onGone)
  }, [refreshMe])

  if (me.loading && !me.data && !me.error) {
    return (
      <div className="text-muted-foreground flex min-h-screen items-center justify-center text-body">
        CoreX Pro
      </div>
    )
  }

  // An unreadable /api/auth/me is treated as signed out on purpose. The other
  // reading, carry on and hope, produces a dashboard whose every panel has
  // failed and whose buttons all do nothing, which is worse than a login form
  // saying what went wrong.
  const signedIn = !!me.data && (!me.data.auth_enabled || me.data.authenticated)
  if (!signedIn) {
    return <LoginScreen me={me.data} error={me.error} onSignedIn={() => void refreshMe()} />
  }

  return (
    <Dashboard
      me={me.data}
      refreshMe={() => void refreshMe()}
      dark={dark}
      toggleTheme={toggle}
    />
  )
}

function Dashboard({
  me,
  refreshMe,
  dark,
  toggleTheme,
}: {
  me: Me | null
  refreshMe: () => void
  dark: boolean
  toggleTheme: () => void
}) {
  const [tab, setTab] = React.useState(() => location.hash.replace("#", "") || "v4/home")
  const [job, setJob] = React.useState<Job | null>(null)
  // Which service is mid-action, so its own card shows it, and which box-wide
  // command is running, so its panel does.
  const [busy, setBusy] = React.useState<string | null>(null)
  const [runningAction, setRunningAction] = React.useState<string | null>(null)
  // Which panel owns the current job's output. Separate from runningAction,
  // which is cleared the instant the job finishes: reading it to decide
  // whether the output already has a home meant the answer was always "no" by
  // the time there was any output to place, and the report appeared twice.
  const [jobOwner, setJobOwner] = React.useState<string | null>(null)
  // Command output kept per action, so switching tabs does not throw away the
  // health report you just ran.
  const [outputs, setOutputs] = React.useState<Record<string, string>>({})
  const [logs, setLogs] = React.useState<{ container: string; label: string } | null>(null)
  const [drill, setDrill] = React.useState<Consumer | null>(null)
  const [powerBusy, setPowerBusy] = React.useState<PowerMode | null>(null)
  const [ioGuardBusy, setIoGuardBusy] = React.useState(false)
  // A step-up confirmation, shared by anything the server guards. guard()
  // runs the action, and if the server asks for a factor it collects one and
  // runs the same action again.
  const { guard, dialog: stepupDialog } = useStepup(me)

  // The v4 layout lives in the same hash, as `v4/<place>[/<view or service>]`,
  // so a link to either layout can be pasted into Telegram. `view` is what is
  // on screen: a v4 place, or the classic section a v4 place still hosts.
  const v4 = tab.startsWith("v4")
  const [, place = "home", sub = ""] = v4 ? tab.split("/") : []
  const subviews = (V4_SUBVIEWS[place] ?? []).filter((x) => x.id !== "account" || me?.auth_enabled)
  const subview = place === "services" ? subviews.find((x) => x.id === sub) : subviews.find((x) => x.id === sub) ?? subviews[0]
  const view = !v4
    ? tab
    : place === "services"
      ? subview?.id === "updates" ? "updates" : "v4services"
      : subview ? subview.legacy : place

  const state = usePoll(api.state, 30_000)
  // 15s while idle. An action refreshes it immediately when the job ends, so a
  // badge is never more than a moment behind what the box is doing.
  const services = usePoll(api.services, 15_000)
  // Held back until the Storage tab is opened. This one shells out to
  // `corex manage storage`, which walks /var/lib/docker and every service
  // directory: 26.7 seconds measured on this box, fired on every page load by
  // every visitor whether or not they ever looked at Storage.
  const storage = usePoll(api.storage, 0, view === "storage")
  // 20s, matching the blackbox sampler: polling faster shows the same numbers
  // twice, and this call walks both disks and Kuma's database.
  // The heavy half: both disks, Kuma's database and a cached `du`. Every 45
  // seconds is plenty for numbers that move that slowly.
  const overview = usePoll(api.overview, 45_000)
  // The light half, pushed every five seconds so the tiles move on their own.
  const vitals = useStream<Vitals>(api.vitalsStreamURL, view === "overview")
  const ports = usePoll(api.ports, 0, view === "system" || view === "network")
  const catalogue = usePoll(api.catalogue, 0, view === "catalogue" || view === "v4services")
  // The ledger, read only by the v4 places. A minute matches how often the
  // agent folds its findings; events move when a job ends, which refreshes it.
  const findings = usePoll(api.findings, 60_000, v4)
  const events = usePoll(api.events, 30_000, v4)
  const containers = usePoll(api.containers, 30_000, view === "v4services")
  // When the list last arrived, for "checked 20s ago". Taken when the data
  // changes, not on every render, or it would always read "just now".
  const findingsAt = React.useMemo(() => (findings.data ? Date.now() / 1000 : 0), [findings.data])

  React.useEffect(() => {
    location.hash = tab
  }, [tab])

  const { collapsed, toggle: toggleCollapsed } = useSidebar()
  // The drawer on a phone, and the palette on every screen.
  const [navOpen, setNavOpen] = React.useState(false)
  const [paletteOpen, setPaletteOpen] = React.useState(false)
  usePaletteHotkey(setPaletteOpen)

  // Choosing a section always closes the drawer. Leaving it open over the
  // page you just asked for is the one thing a drawer must not do.
  const go = React.useCallback((id: string) => {
    setTab(id)
    setNavOpen(false)
  }, [])

  const svcList: Service[] = services.data ?? []
  const counts = React.useMemo(() => {
    const c = { healthy: 0, unhealthy: 0, other: 0 }
    for (const s of svcList) {
      if (s.status === "HEALTHY") c.healthy++
      else if (s.status === "UNHEALTHY") c.unhealthy++
      else c.other++
    }
    return c
  }, [svcList])

  const fail = (label: string, e: unknown) => {
    setBusy(null)
    setRunningAction(null)
    setJob({
      id: "",
      state: "failed",
      label,
      output: e instanceof Error ? e.message : String(e),
    })
  }

  const runService = async (svc: Pick<Service, "name" | "label">, action: ServiceAction) => {
    // Remove asks for step-up on the server, so it goes through guard(),
    // which collects a factor and runs the same call again.
    if (action === "remove") {
      void guard(`Removing ${svc.label}`, async () => {
        const started = await api.act(svc.name, action)
        setJobOwner(null)
        setJob(started)
        if (started.state === "running") setBusy(svc.name)
        else void services.refresh()
      }).catch((e) => fail(`remove ${svc.name}`, e))
      return
    }
    setBusy(svc.name)
    setJobOwner(null)
    setJob({ id: "", state: "running", label: `${action} ${svc.name}`, output: "" })
    try {
      const started = await api.act(svc.name, action)
      setJob(started)
      if (started.state !== "running") {
        setBusy(null)
        void services.refresh()
      }
    } catch (e) {
      fail(`${action} ${svc.name}`, e)
    }
  }

  /**
   * Ask the registries now.
   *
   * Deliberately not a job: it changes nothing on the box, so it opens no log
   * panel and takes no lock. The agent returns as soon as the refresh is
   * started and the page keeps showing the previous answer, which is why the
   * only visible change is the spinner on the button until the next poll
   * brings the new one.
   */
  const checkUpdates = async () => {
    try {
      await api.checkUpdates()
    } catch {
      // A failed check must not replace a good answer with an error. The
      // timestamp on screen still says how old what you are looking at is.
      return
    }
    void overview.refresh()
  }

  // One scheduled task, now. Its output lands in the Maintenance tab, which
  // is where the schedule and the last outcome already are.
  const runMaintenance = (task: MaintenanceTaskName) => {
    setRunningAction(task)
    setJobOwner(task)
    setJob({ id: "", state: "running", label: task, output: "" })
    // os-upgrade is the only one the server guards, so guard() is a no-op for
    // the other three and prompts for exactly the one that needs it.
    void guard(`Upgrading the operating system packages`, async () => {
      setJob(await api.maintenance(task))
    }).catch((e) => fail(task, e))
  }

  // Rebooting or shutting the machine down. The job panel carries the reply,
  // and for a reboot the next poll failing is the machine actually going, so
  // nothing here tries to hide that.
  const runPower = (mode: PowerMode) => {
    setJobOwner(null)
    void guard(mode === "shutdown" ? "Shutting the machine down" : "Rebooting the machine", async () => {
      setPowerBusy(mode)
      setJob({ id: "", state: "running", label: mode, output: "" })
      try {
        setJob(await api.power(mode))
      } catch (e) {
        setPowerBusy(null)
        throw e
      }
    }).catch((e) => {
      setPowerBusy(null)
      fail(mode, e)
    })
  }

  const saveIoGuard = (settings: IoGuardSettings) => {
    void guard("Changing automatic restart", async () => {
      setIoGuardBusy(true)
      try {
        await api.ioGuard(settings)
        // The guard is told to reread its config and writes its status on the
        // next five second cycle, so the refresh waits that long.
        await new Promise((r) => window.setTimeout(r, 6_000))
        await overview.refresh()
      } finally {
        setIoGuardBusy(false)
      }
    }).catch((e) => fail("automatic restart", e))
  }

  // Behind step-up like the guard: the schedule decides when backups and upgrades run.
  const saveSchedule = (task: string, change: ScheduleChange) =>
    guard(`Changing the ${task} schedule`, async () => {
      await api.maintenanceSchedule(task, change)
      await overview.refresh()
    }).catch((e) => {
      fail(`${task} schedule`, e)
      throw e
    })

  // Box-wide commands: health, watchdog, network-check, route-list, doctor,
  // cleanup and update-all. Their output lands in the panel that asked.
  const runBox = async (action: string) => {
    setRunningAction(action)
    setJobOwner(action)
    setJob({ id: "", state: "running", label: action, output: "" })
    try {
      const started =
        action === "update-all"
          ? await api.updateAll()
          : action === "cleanup" || action === "cleanup-preview"
            ? await api.cleanup(action === "cleanup-preview")
            : await api.run(action as RunAction)
      setJob(started)
      if (started.state !== "running") {
        setRunningAction(null)
        setOutputs((o) => ({ ...o, [action]: started.output }))
        if (action.startsWith("cleanup")) void storage.refresh()
      }
    } catch (e) {
      fail(action, e)
    }
  }

  const onJobFinished = React.useCallback(
    (finished: Job) => {
      setBusy(null)
      if (runningAction) {
        setOutputs((o) => ({ ...o, [runningAction]: finished.output }))
        setRunningAction(null)
      }
      void services.refresh()
      void state.refresh()
      void catalogue.refresh()
      void overview.refresh()
      if (v4) {
        void events.refresh()
        void containers.refresh()
      }
      if (runningAction?.startsWith("cleanup")) void storage.refresh()
    },
    [runningAction, services, state, catalogue, storage, overview, v4, events, containers]
  )

  // The agent serialises jobs, so one running action locks the rest.
  const locked = job?.state === "running"

  // Re-read everything now, rather than waiting out the poll intervals, which
  // run from 15 seconds to 45. The button spins while it does: without that
  // there is no way to tell a refresh that ran from a button that does
  // nothing, which is exactly how it read.
  const [refreshing, setRefreshing] = React.useState(false)
  const refreshAll = React.useCallback(() => {
    setRefreshing(true)
    void Promise.allSettled([
      services.refresh(),
      state.refresh(),
      storage.refresh(),
      ports.refresh(),
      catalogue.refresh(),
      overview.refresh(),
    ]).finally(() => setRefreshing(false))
  }, [services, state, storage, ports, catalogue, overview])

  // Refresh either way. A logout call that failed to reach the server still
  // has to be reflected here, or the page claims a session it may not have.
  const signOut = async () => {
    try {
      await auth.logout()
    } finally {
      refreshMe()
    }
  }

  // A classic section id, as a link in whichever layout is showing.
  const dest = (legacy: string) => {
    if (!v4) return legacy
    for (const [p, views] of Object.entries(V4_SUBVIEWS)) {
      const x = views.find((v) => v.legacy === legacy)
      if (x) return x.id === "list" ? `v4/${p}` : `v4/${p}/${x.id}`
    }
    return "v4/home"
  }

  const ctx: Ctx = {
    go: (path) => go(`v4/${path}`),
    services: svcList,
    metrics: overview.data?.metrics ?? null,
    findings: {
      data: findings.data,
      error: findings.error,
      at: findingsAt,
    },
    events: events.data,
    eventsError: events.error,
    locked,
    busy,
    runService: (svc, action) => void runService(svc, action),
    runBox: (action) => void runBox(action),
    openLogs: (svc) => setLogs({ container: svc.container, label: svc.label }),
    openJob: (id) => api.job(id),
    agentOk: state.data ? state.data.agent_ok : true,
  }

  const subnav = subviews.length > 0 && (
    <Segmented
      label={`Views in ${place}`}
      value={subview?.id ?? "list"}
      onChange={(id) => go(id === "list" ? `v4/${place}` : `v4/${place}/${id}`)}
      options={subviews.map((x) => ({ value: x.id, label: x.label }))}
    />
  )

  // Everything the palette can reach, assembled here because this is where
  // the handlers already live. A palette that defines its own actions is a
  // second place for an action to be wrong.
  const paletteItems: PaletteItem[] = React.useMemo(() => {
    const sections: PaletteItem[] = navItems(me?.auth_enabled, v4).map((i) => ({
      id: `go:${i.id}`,
      group: "Go to",
      label: i.label,
      hint: i.hint,
      icon: i.icon,
      run: () => go(i.id),
    }))
    if (v4)
      for (const [p, views] of Object.entries(V4_SUBVIEWS))
        for (const x of views)
          if (x.id !== "account" || me?.auth_enabled)
            sections.push({
              id: `go:v4/${p}/${x.id}`,
              group: "Go to",
              label: `${p[0].toUpperCase()}${p.slice(1)}: ${x.label}`,
              icon: navItems(false, true).find((i) => i.id === `v4/${p}`)?.icon,
              run: () => go(`v4/${p}/${x.id}`),
            })

    const commands: PaletteItem[] = [
      { id: "run:health", label: "Run the hardware health report", to: "health", action: "health" },
      { id: "run:watchdog", label: "Run the resource watchdog", to: "health", action: "watchdog" },
      { id: "run:doctor", label: "Run the doctor", to: "health", action: "doctor" },
      { id: "run:network-check", label: "Check the network and certificates", to: "network", action: "network-check" },
      { id: "run:route-list", label: "List the Traefik routes", to: "network", action: "route-list" },
      { id: "run:cleanup-preview", label: "Preview what a cleanup would reclaim", to: "storage", action: "cleanup-preview" },
      // Same name and same destination as the button it runs. It said "Update
      // every service" and sent you to System, where that control no longer
      // exists, and it now updates CoreX as well as the services, so the old
      // name was wrong twice over. An action keeps one name through the flow.
      { id: "run:update-all", label: "Update everything", to: "updates", action: "update-all" },
    ].map((c) => ({
      id: c.id,
      group: "Run",
      label: c.label,
      icon: PlayIcon,
      keywords: c.action,
      disabled: locked,
      run: () => {
        go(dest(c.to))
        void runBox(c.action)
      },
    }))

    const svcActions: PaletteItem[] = svcList.flatMap((svc) => [
      {
        id: `restart:${svc.name}`,
        group: "Services",
        label: `Restart ${svc.label}`,
        icon: RotateCwIcon,
        keywords: `${svc.name} ${svc.container}`,
        disabled: locked || !svc.enabled,
        run: () => void runService(svc, "restart"),
      },
      {
        id: `logs:${svc.name}`,
        group: "Services",
        label: `Logs for ${svc.label}`,
        icon: ScrollTextIcon,
        keywords: `${svc.name} ${svc.container}`,
        run: () => setLogs({ container: svc.container, label: svc.label }),
      },
      ...(svc.urls ?? []).slice(0, 1).map((url) => ({
        id: `open:${svc.name}`,
        group: "Services",
        label: `Open ${svc.label}`,
        hint: url,
        icon: ExternalLinkIcon,
        keywords: `${svc.name} ${url}`,
        run: () => window.open(url, "_blank", "noopener"),
      })),
    ])

    const view: PaletteItem[] = [
      {
        id: "view:refresh",
        group: "This page",
        label: "Refresh everything",
        icon: RefreshCwIcon,
        run: refreshAll,
      },
      {
        id: "view:theme",
        group: "This page",
        label: dark ? "Switch to the light theme" : "Switch to the dark theme",
        icon: dark ? SunIcon : MoonIcon,
        run: toggleTheme,
      },
      ...(me?.auth_enabled
        ? [
            {
              id: "view:signout",
              group: "This page",
              label: "Sign out",
              icon: LogOutIcon,
              run: () => void signOut(),
            } as PaletteItem,
          ]
        : []),
    ]

    return [...sections, ...commands, ...svcActions, ...view]
  }, [me?.auth_enabled, svcList, locked, dark, go, v4])

  const sidebar = (mobile: boolean) => (
    <SidebarBody
      tab={tab}
      onSelect={go}
      authEnabled={me?.auth_enabled}
      collapsed={mobile ? false : collapsed}
      onToggleCollapse={mobile ? undefined : toggleCollapsed}
      onOpenPalette={() => {
        setNavOpen(false)
        setPaletteOpen(true)
      }}
      version={state.data?.version}
      serverIp={state.data?.server_ip}
      v4={v4}
      onSwitchLayout={() => go(v4 ? "overview" : "v4/home")}
    />
  )

  return (
    <div className="min-h-screen">
      {/* First in the tab order, so a keyboard gets past twenty navigation
          entries in one press. The section is in the URL hash, so the click
          is handled here: following the link would read as a section change. */}
      <a
        href="#content"
        onClick={(e) => {
          e.preventDefault()
          document.getElementById("content")?.focus()
        }}
        className="bg-card text-foreground text-body sr-only rounded-md border px-3 py-2 focus:not-sr-only focus:fixed focus:top-2 focus:left-2 focus:z-50"
      >
        Skip to content
      </a>
      {/* The nav is a fixed column on a wide screen, so it cannot be scrolled
          away from and nothing rendered on the page can push it off. */}
      <aside
        data-nav="sidebar"
        className={`bg-card fixed inset-y-0 left-0 z-30 hidden border-r transition-[width] duration-(--dur) ease-(--ease) md:flex md:flex-col ${
          collapsed ? "md:w-16" : "md:w-60"
        }`}
      >
        {sidebar(false)}
      </aside>

      {/* The same body in a drawer on a phone. One list, two presentations:
          two lists drift, and the one that drifts is always the phone. */}
      <Sheet open={navOpen} onOpenChange={setNavOpen}>
        <SheetContent title="Sections">{sidebar(true)}</SheetContent>
      </Sheet>

      <div className={collapsed ? "md:pl-16" : "md:pl-60"}>
        <header className="bg-background/85 sticky top-0 z-20 border-b backdrop-blur">
          <div className="flex items-center gap-2 px-3 py-2.5 sm:px-5">
            <Button
              data-nav="mobile-trigger"
              size="icon"
              variant="ghost"
              className="md:hidden"
              onClick={() => setNavOpen(true)}
              aria-label="Open the sections menu"
            >
              <MenuIcon />
            </Button>
            <span className="text-title font-semibold tracking-tight">
              CoreX <span className="text-muted-foreground font-normal">Pro</span>
            </span>
            {state.data?.domain && (
              <span className="text-muted-foreground hidden font-mono text-small lg:inline">
                {state.data.domain}
              </span>
            )}

            <div className="ml-auto flex items-center gap-1">
              <Button
                size="icon"
                variant="ghost"
                className="md:hidden"
                onClick={() => setPaletteOpen(true)}
                aria-label="Search sections and services"
              >
                <SearchIcon />
              </Button>
              {/* Three bare numbers in coloured pills said nothing: a red 2
                  beside a green 16 is only legible to whoever wrote it, and
                  the obvious thing to do with "2 are down" is to go and look
                  at them, which this had no way to do. It is one control now,
                  it says what each number counts, and it lands on Services. */}
              {svcList.length > 0 && (
                <button
                  type="button"
                  onClick={() => go(v4 ? "v4/services" : "services")}
                  aria-label={`${counts.healthy} healthy, ${counts.unhealthy} unhealthy, ${counts.other} neither. Go to Services.`}
                  title="Go to Services"
                  className="hover:bg-muted focus-visible:ring-ring mr-1 hidden items-center gap-1.5 rounded-md px-1.5 py-1 transition-colors duration-(--dur-fast) ease-(--ease) focus-visible:ring-2 focus-visible:outline-none sm:flex"
                >
                  <HeaderCount tone="bg-ok" n={counts.healthy} word="up" />
                  {counts.unhealthy > 0 && (
                    <HeaderCount tone="bg-destructive" n={counts.unhealthy} word="down" />
                  )}
                  {counts.other > 0 && (
                    <HeaderCount tone="bg-muted-foreground" n={counts.other} word="other" />
                  )}
                </button>
              )}
              <Button
                size="icon"
                variant="ghost"
                onClick={refreshAll}
                disabled={refreshing}
                aria-label="Refresh everything now"
                title="Re-read every panel now, instead of waiting for the next poll"
              >
                <RefreshCwIcon className={refreshing ? "animate-spin" : undefined} />
              </Button>
              <Button size="icon" variant="ghost" onClick={toggleTheme} aria-label="Toggle theme">
                {dark ? <SunIcon /> : <MoonIcon />}
              </Button>
              {me?.auth_enabled && (
                <>
                  <span className="text-muted-foreground hidden text-small sm:inline">
                    {me.display_name || me.username}
                  </span>
                  <Button
                    size="icon"
                    variant="ghost"
                    aria-label="Sign out"
                    title="Sign out"
                    onClick={() => void signOut()}
                  >
                    <LogOutIcon />
                  </Button>
                </>
              )}
            </div>
          </div>
        </header>

        <main
          id="content"
          tabIndex={-1}
          className={`mx-auto flex w-full max-w-[90rem] flex-col gap-4 p-3 outline-none sm:p-5 ${v4 ? "pb-20 md:pb-5" : ""}`}
        >
          {!v4 ? (
            <PageHeader title={navLabel(tab, me?.auth_enabled)} />
          ) : (
            view !== "home" && view !== "activity" && view !== "v4services" && (
              <div className="flex flex-col gap-3">
                <PlaceHeader title={`${place[0].toUpperCase()}${place.slice(1)}`} />
                {subnav}
              </div>
            )
          )}

          {/* Banners and the running job sit under the header, never above the
              navigation. On a phone the nav is the menu button in that header,
              so nothing here can push the way out of a section off screen. */}
          <div className="flex flex-col gap-3 empty:hidden">
            {state.data && !state.data.agent_ok && (
              <Card className="border-destructive/50">
                <CardContent className="flex items-start gap-2 text-body">
                  <AlertTriangleIcon className="text-destructive mt-0.5 size-4 shrink-0" />
                  <div>
                    <p className="font-medium">
                      The action agent is unreachable, so no button here can work.
                    </p>
                    <p className="text-muted-foreground mt-1 text-small">
                      {state.data.agent_error || "no detail"}. Check it with{" "}
                      <code className="text-foreground">sudo corex manage agent test</code>, which
                      also reports whether this container can see the socket.
                    </p>
                  </div>
                </CardContent>
              </Card>
            )}

            {(services.error || state.error) && (
              <Card className="border-destructive/50">
                <CardContent className="text-body">
                  <p className="font-medium">Could not load the dashboard data.</p>
                  <p className="text-muted-foreground mt-1 font-mono text-small break-all">
                    {services.error || state.error}
                  </p>
                </CardContent>
              </Card>
            )}

            <JobPanel
              job={job}
              setJob={(j) => {
                setJob(j)
                if (!j) setJobOwner(null)
              }}
              onFinished={onJobFinished}
              hasHome={!!jobOwner && OUTPUT_HAS_A_HOME.includes(jobOwner)}
            />
          </div>

          {view === "overview" && (
            <OverviewTab
              data={overview.data as Overview | null}
              vitals={vitals.data}
              live={vitals.live}
              loading={overview.loading}
              error={overview.error}
              onDrill={setDrill}
            />
          )}
          {view === "services" && (
            <ServicesTab
              services={svcList}
              updates={overview.data?.metrics?.updates ?? null}
              loading={services.loading}
              busy={busy}
              locked={locked}
              onAction={runService}
              onLogs={(svc) => setLogs({ container: svc.container, label: svc.label })}
            />
          )}
          {view === "health" && (
            <HealthTab
              showChart={!v4}
              metrics={overview.data?.metrics ?? null}
              outputs={outputs}
              running={runningAction}
              locked={locked}
              onRun={runBox}
            />
          )}
          {view === "storage" && (
            <StorageTab
              metrics={overview.data?.metrics ?? null}
              raw={storage.data?.output ?? ""}
              loading={overview.loading}
              error={storage.error}
              busy={!!runningAction?.startsWith("cleanup")}
              locked={locked}
              onCleanup={(dryRun) => runBox(dryRun ? "cleanup-preview" : "cleanup")}
            />
          )}
          {view === "network" && (
            <NetworkTab
              services={svcList}
              state={state.data}
              outputs={outputs}
              running={runningAction}
              locked={locked}
              onRun={runBox}
            />
          )}
          {view === "catalogue" && (
            <CatalogueTab entries={catalogue.data ?? []} loading={catalogue.loading} />
          )}
          {view === "updates" && (
            <UpdatesTab
              services={services.data ?? []}
              updates={overview.data?.metrics?.updates ?? null}
              os={overview.data?.metrics?.os_updates ?? null}
              // busy, not runningAction. runService sets busy to the service
              // name and never touches runningAction, so the per service
              // spinner and progress in this tab could never appear: the card
              // compared its own name against a value that only ever holds a
              // maintenance task or a box level action.
              busy={busy ?? runningAction}
              job={job}
              locked={locked}
              onAction={runService}
              onUpdateAll={() => void runBox("update-all")}
              onCheck={() => void checkUpdates()}
              onOsUpgrade={() => runMaintenance("os-upgrade")}
            />
          )}
          {view === "maintenance" && (
            <MaintenanceTab
              data={overview.data?.metrics?.maintenance ?? null}
              outputs={outputs}
              running={runningAction}
              locked={locked}
              onRun={runMaintenance}
              onSchedule={v4 ? saveSchedule : undefined}
            />
          )}
          {view === "v4machine" && <MachineNow ctx={ctx} state={state.data} />}
          {view === "v4power" && (
            <div className="grid gap-6 lg:grid-cols-2">
              <PowerCard metrics={overview.data?.metrics ?? null} busy={powerBusy} onPower={runPower} />
              <IoGuardCard data={overview.data?.metrics?.io_guard ?? null} busy={ioGuardBusy} onSave={saveIoGuard} />
            </div>
          )}
          {view === "system" && (
            <SystemTab
              state={state.data}
              ports={ports.data ?? []}
              metrics={overview.data?.metrics ?? null}
              powerBusy={powerBusy}
              onPower={runPower}
              ioGuardBusy={ioGuardBusy}
              onIoGuard={saveIoGuard}
              showPower={!v4}
            />
          )}
          {view === "account" && <AccountTab me={me} refresh={refreshMe} />}

          {view === "home" && <Home ctx={ctx} />}
          {view === "activity" && <Activity ctx={ctx} />}
          {view === "v4services" && (
            <Services
              ctx={ctx}
              selected={sub || null}
              tabs={subnav}
              containers={containers.data ?? []}
              catalogue={catalogue.data ?? []}
              updates={overview.data?.metrics?.updates?.services ?? {}}
            />
          )}

          {/* The wide layout carries these in the sidebar footer. A phone
              never sees that, so they are repeated once at the bottom. */}
          <footer className="text-muted-foreground pb-4 text-center text-small md:hidden">
            {state.data?.version && <>CoreX Pro v{state.data.version} · </>}
            {state.data?.server_ip}
          </footer>
        </main>
      </div>

      {/* On a phone the v4 places are a bottom bar, in reach of a thumb.
          Settings stays in the menu, which is a place visited rarely. */}
      {v4 && (
        <nav aria-label="Places" className="bg-card fixed inset-x-0 bottom-0 z-30 flex border-t md:hidden">
          {navItems(me?.auth_enabled, true)
            .filter((i) => i.id !== "v4/settings")
            .map((i) => {
              const active = tab === i.id || tab.startsWith(`${i.id}/`)
              return (
                <button
                  key={i.id}
                  type="button"
                  onClick={() => go(i.id)}
                  aria-current={active ? "page" : undefined}
                  className={`flex flex-1 flex-col items-center gap-0.5 py-2 text-micro ${active ? "text-foreground" : "text-muted-foreground"}`}
                >
                  <i.icon className="size-5" aria-hidden />
                  {i.label}
                </button>
              )
            })}
        </nav>
      )}

      <CommandPalette open={paletteOpen} onOpenChange={setPaletteOpen} items={paletteItems} />

      <ConsumersDialog
        mode={drill}
        metrics={overview.data?.metrics ?? null}
        onClose={() => setDrill(null)}
      />

      <LogsDialog
        container={logs?.container ?? null}
        label={logs?.label ?? ""}
        onClose={() => setLogs(null)}
      />

      {stepupDialog}
    </div>
  )
}
