import {
  ActivityIcon,
  CalendarClockIcon,
  HomeIcon,
  SettingsIcon,
  GaugeIcon,
  HardDriveIcon,
  HeartPulseIcon,
  LayoutGridIcon,
  ArrowUpCircleIcon,
  MonitorIcon,
  NetworkIcon,
  ServerIcon,
  UserRoundIcon,
  type LucideIcon,
} from "lucide-react"

/**
 * The sections, and the groups they sit in.
 *
 * One list, read by the sidebar, the drawer and the command palette, because
 * a section that exists in the nav and not in the palette is a section nobody
 * finds twice. The grouping is by what you came here to do: watch the box,
 * change what runs on it, look into a number, or administer the machine.
 */
export type NavItem = {
  id: string
  label: string
  icon: LucideIcon
  /** One line in the command palette, where there is no surrounding page to explain the name. */
  hint: string
}

export type NavGroup = {
  /** Absent for a group that needs no label, which is any group of one. */
  title?: string
  items: NavItem[]
}

const GROUPS: NavGroup[] = [
  {
    items: [
      { id: "overview", label: "Overview", icon: GaugeIcon, hint: "Temperature, load, memory and what is consuming them" },
    ],
  },
  {
    title: "Services",
    items: [
      { id: "services", label: "Services", icon: ServerIcon, hint: "Start, stop, repair, update and read logs" },
      { id: "catalogue", label: "Catalogue", icon: LayoutGridIcon, hint: "Everything CoreX can install, and what is installed" },
      { id: "updates", label: "Updates", icon: ArrowUpCircleIcon, hint: "New images per service, and the supervised Ubuntu upgrade" },
    ],
  },
  {
    title: "Monitoring",
    items: [
      { id: "health", label: "Health", icon: HeartPulseIcon, hint: "Hardware report, watchdog findings and the doctor" },
      { id: "storage", label: "Storage", icon: HardDriveIcon, hint: "Disks, what fills them, and what can be reclaimed" },
      { id: "network", label: "Network", icon: NetworkIcon, hint: "Addresses, certificates and the LAN fast path" },
    ],
  },
  {
    title: "Machine",
    items: [
      { id: "maintenance", label: "Maintenance", icon: CalendarClockIcon, hint: "The schedule, and what each task last did" },
      { id: "system", label: "System", icon: MonitorIcon, hint: "Host details, published ports, updates and power" },
    ],
  },
]

/**
 * The v4 layout: five places, ids prefixed `v4/` so they live in the same
 * hash as the classic sections and either layout can be pasted as a link.
 */
const V4_GROUPS: NavGroup[] = [
  {
    items: [
      { id: "v4/home", label: "Home", icon: HomeIcon, hint: "Whether anything needs you, and what to press" },
      { id: "v4/services", label: "Services", icon: ServerIcon, hint: "Every service, its state, updates and logs" },
      { id: "v4/machine", label: "Machine", icon: MonitorIcon, hint: "Temperature, load, disks, network and power" },
      { id: "v4/activity", label: "Activity", icon: ActivityIcon, hint: "Everything that happened, and who started it" },
      { id: "v4/settings", label: "Settings", icon: SettingsIcon, hint: "Maintenance schedule, power, the disk guard and your account" },
    ],
  },
]

/**
 * The views inside a v4 place that are, for now, the classic sections. Each
 * maps to the classic tab id it renders, so nothing the classic layout can do
 * is missing from v4 while the places are rebuilt one at a time.
 */
export const V4_SUBVIEWS: Record<string, { id: string; label: string; legacy: string }[]> = {
  services: [
    { id: "list", label: "List", legacy: "services" },
    { id: "updates", label: "Updates", legacy: "updates" },
  ],
  machine: [
    { id: "now", label: "Now", legacy: "v4machine" },
    { id: "live", label: "Live", legacy: "overview" },
    { id: "health", label: "Health", legacy: "health" },
    { id: "storage", label: "Storage", legacy: "storage" },
    { id: "network", label: "Network", legacy: "network" },
    { id: "system", label: "System", legacy: "system" },
  ],
  settings: [
    { id: "maintenance", label: "Maintenance", legacy: "maintenance" },
    { id: "power", label: "Power", legacy: "v4power" },
    { id: "account", label: "Account", legacy: "account" },
  ],
}

const ACCOUNT: NavItem = {
  id: "account",
  label: "Account",
  icon: UserRoundIcon,
  hint: "Password, two-factor, passkeys and the access log",
}

/**
 * Account appears only once the dashboard has accounts of its own. Before
 * that there is nothing to manage: Traefik basic auth has no notion of who
 * you are.
 */
export function navGroups(authEnabled: boolean | undefined, v4 = false): NavGroup[] {
  if (v4) return V4_GROUPS
  if (!authEnabled) return GROUPS
  return GROUPS.map((g) =>
    g.title === "Machine" ? { ...g, items: [...g.items, ACCOUNT] } : g
  )
}

export function navItems(authEnabled: boolean | undefined, v4 = false): NavItem[] {
  return navGroups(authEnabled, v4).flatMap((g) => g.items)
}

export function navLabel(id: string, authEnabled: boolean | undefined): string {
  return navItems(authEnabled).find((i) => i.id === id)?.label ?? "Overview"
}

