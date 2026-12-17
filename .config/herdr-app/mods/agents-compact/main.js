// Vendored copy of the shipped `agents` mod (cloned, the app replaces the
// shipped one on every start), under another name so it is never replaced. The
// only changes are the program name under an agent hidden when the tab already
// says it, the popup naming this mod, and an agent row showing only the agent's
// own title, or a tab named like its space, the space name when neither, a pinned terminal
// staying in Pinned while its recorded agent runs unreported, and pinned agents
// kept in the order they are dragged into, saved per mod, and a Hold group at the
// bottom for agents waiting on someone's reply, and a child row for each running
// `Claude Code` subagent, read from terminal labels, folded into a count until
// opened, a click opening its live transcript. Nothing in the list moves by itself: no spinner, a time only on working and
// blocked rows, a drop across a line pins, holds or frees a row, the
// Priority sort replaced by Fixed order, one list without headers, lines
// setting pinned rows apart on top and held ones at the bottom, in the order
// rows are dragged into, and the palm, the pin and the status mark each in a
// column of its own at the row's end, filled on hover, so they always line up. Cloned from `Herdr` app
// 0.1.12, the version is also in `mod.json`. Recheck against the shipped mod
// after an app update.
//
// Agents in Fixed order or grouped by space, a folded parent shows its subagent count in blue, red when one needs you.

import { View, div, image, svg } from "gpui-kit";
import { v_flex, h_flex, ScrollHandle } from "gpui-base";
import { agents, terminals, panes, focused, spaces, run, hc, theme, shared, setShared, setAgentOrder, openOverlay, closeOverlay, props, window, layout } from "herdr";

// A held agent waits on a reply from whoever owns its task, it stays held, at the
// bottom, until released by hand. Kept as a label on the terminal like the pin, so it
// survives a restart and ends with the terminal, written through `hc label`
// since no `run` command sets a label. It takes a `machine/t7` address as is.
const HOLD_LABEL = "agents.hold";

// A running `Claude Code` subagent, kept by its hook as one label on the parent terminal.
const SUBAGENT_LABEL = /^agents\.(call|subagent)\.([A-Za-z0-9_-]{1,64})$/;

function find(node, id) {
  if (node?.id === id) return node;
  for (const child of node?.children ?? []) {
    const found = find(child, id);
    if (found) return found;
  }
  return null;
}

// The sidebar's rail goes by its width, not a flag: dragging its edge narrows it too.
const narrow = () => (find(layout(), "sidebar")?.size?.px ?? Infinity) < 160;

// To the rail (on macOS wide enough for the traffic lights), or back to the width it had.
function toggleSidebar() {
  const width = find(layout(), "sidebar")?.size?.px;
  if (!narrow()) setShared("sidebar.width", width);
  // Mods edited before the rail went by width still read the flag.
  setShared("sidebar.collapsed", !narrow());
  run("layout.resize", { id: "sidebar", px: narrow() ? (shared("sidebar.width") ?? 268) : window()?.platform === "macos" ? 76 : 44 });
}

const clean = (s) => (s ?? "").replace(/^[^\p{L}\p{N}]+/u, "").trim();

function lead(tab, all = panes()) {
  const mine = all.filter(p => p.tab === tab.id && p.terminal);
  return mine.find(p => p.program?.agent) ?? mine.find(p => p.focused) ?? mine[0];
}

function title(tab, l) {
  const prog = l?.program?.name;
  const live = clean(l?.title);
  const telling = live && live !== prog && !/^[~/]|^[A-Za-z]:\\/.test(live) && !live.includes("@") && live.toLowerCase() !== l?.program?.key;
  return (tab.name === prog || !tab.named) && telling ? live : tab.name;
}
const RANK = { blocked: 4, done: 3, working: 2, idle: 1 };
// A sub-agent without a pane isn't in agents(): its raw word, error counting as
// blocked. It's never done: it reports to its parent, and the parent's done is the news.
const kidStatus = (k, listed) => {
  const s = listed.get(k.address) ?? k.status;
  return s === "error" ? "blocked" : s === "done" ? "idle" : s;
};
const SORTS = [
  // The id stays `priority`, the choice is kept under it in shared storage.
  { id: "priority", label: "Fixed order", icon: "clock" },
  { id: "grouped", label: "Grouped by space", icon: "layers" },
];
const sortOf = () => SORTS.find((s) => s.id === shared("agents.sort")) ?? SORTS[0];

function duration(ms) {
  const m = Math.floor(ms / 60000);
  if (m < 1) return "<1m";
  if (m < 60) return `${m}m`;
  const h = Math.floor(m / 60);
  return h < 24 ? `${h}h` : `${Math.floor(h / 24)}d`;
}

// The agent's icon from the app's program table: a one-color glyph or a picture.
function icon(p, size, color) {
  if (!p?.icon) return null;
  return p.tint ? svg(p.icon).size(size).flex_none().text_color(color) : image(p.icon).w(size).h(size).flex_none();
}

export default class Agents extends View {
  init(_props, cx) {
    if (props()?.sortMenu) return;
    this.folded = new Set();
    // Agents whose subagent rows are listed, every other one shows only their count.
    this.opened = new Set();
    // Each agent's last state and when it changed (ms), kept across restarts.
    this.changed = JSON.parse(localStorage.getItem("changed") ?? "{}");
    this.pendingPins = JSON.parse(localStorage.getItem("pins") ?? "[]");
    if (!this.pendingPins.length) localStorage.removeItem("pins");
    this.migratingPins = new Set();
    // Pinned addresses in the order they were dragged into, and a drag in progress.
    this.pinOrder = JSON.parse(localStorage.getItem("pins.order") ?? "[]");
    this.moving = null;
    this.overMove = null;
    // Holds asked for but not yet echoed by core, address to wanted value.
    this.holding = new Map();
    // Subagent IDs whose transcript view is starting, so a second click opens no second one.
    this.viewing = new Set();
    // The list's position, held here instead of under its `ag-list` id, which the
    // shipped `agents` mod also uses, so its renders kept scrolling this one back.
    this.scroll = ScrollHandle.new();
    cx.timer.every(30000, (cx) => cx.notify());
  }

  // What was asked wins until core echoes the label, so the row moves at once.
  isHeld(address, labels) {
    if (this.holding.has(address)) return this.holding.get(address);
    return Boolean(labels.get(address)?.[HOLD_LABEL]);
  }

  settleHolds(labels) {
    for (const [address, wanted] of this.holding) {
      if (Boolean(labels.get(address)?.[HOLD_LABEL]) === wanted) this.holding.delete(address);
    }
  }

  // A failed write drops the asked hold, the row goes back to where core has it.
  setHold(address, hold, cx) {
    this.holding.set(address, hold);
    cx.spawn(async (cx) => {
      const result = await hc(["label", address, `${HOLD_LABEL}=${hold ? "1" : ""}`]).catch(() => null);
      if (result?.code === 0) return;
      console.log(`agents-compact: hc label ${address} failed: ${result?.stderr ?? "not run"}`);
      this.holding.delete(address);
      cx.notify();
    });
  }

  // Stamps agents whose state changed. Done and idle count as one: looking at a
  // finished agent turns done into idle, and looking isn't the agent doing anything.
  track(list, now) {
    let dirty = false;
    for (const a of list) {
      const s = a.status === "done" ? "idle" : a.status;
      if (this.changed[a.address]?.s === s) continue;
      this.changed[a.address] = { s, at: now };
      dirty = true;
    }
    if (!dirty) return;
    // Gone and old: the list alone is empty right after a start.
    const listed = new Set(list.map((a) => a.address));
    for (const [k, c] of Object.entries(this.changed)) if (!listed.has(k) && now - c.at > 30 * 86400000) delete this.changed[k];
    localStorage.setItem("changed", JSON.stringify(this.changed));
  }

  // Keep offline pins until their terminal returns, and keep each pending until
  // core echoes the label so a failed write doesn't erase the old pin.
  migratePins(all) {
    const listed = new Map(all.filter((t) => t.state === "live").map((t) => [t.address, t]));
    const pending = this.pendingPins.filter((address) => {
      const terminal = listed.get(address);
      if (!terminal) return true;
      if (terminal.labels?.["herdr.pinned"]) return false;
      if (!this.migratingPins.has(address)) {
        this.migratingPins.add(address);
        run("terminal.pin", { terminal: address, pinned: true });
      }
      return true;
    });
    if (pending.length === this.pendingPins.length) return;
    this.pendingPins = pending;
    if (pending.length) localStorage.setItem("pins", JSON.stringify(pending));
    else localStorage.removeItem("pins");
  }

  // A pin is a label on the terminal, not on the agent, so agents() drops a
  // pinned terminal whose agent runs but is not reported. An agent resumed by a
  // shell that loaded `herdr-agent-resume.fish` before it ran the agent from the
  // command line sits in the shell's process group, so Herdr reads the terminal
  // as `fish`. The resume hook's record still names the agent, so such a
  // terminal keeps its place in Pinned, shaped like an agent without a status.
  // The record is cleared when the agent exits, a plain shell is left out.
  offlinePins(all, list) {
    const allPanes = panes();
    const allSpaces = spaces();
    const programs = new Map(list.map((a) => [a.program?.key, a.program]));
    return all.flatMap((terminal) => {
      if (terminal.state !== "live" || !terminal.labels?.["herdr.pinned"] || this.listed.has(terminal.address)) return [];
      let resumed = null;
      // A cleared record is an empty label. The catch only keeps a corrupt one
      // from breaking the whole panel, the terminal is then left out.
      try {
        resumed = JSON.parse(terminal.labels["resume.record"] || "null")?.agent;
      } catch {}
      if (!resumed) return [];
      const pane = allPanes.find((p) => p.terminal === terminal.address);
      if (!pane) return [];
      const space = allSpaces.find((s) => s.tabs.some((tab) => tab.id === pane.tab));
      // The icon comes from a listed agent of the same program, the shell icon
      // when none is listed.
      return [{ address: terminal.address, pane: pane.pane, space: space?.id, space_name: space?.name ?? "", tab: pane.tab, title: pane.title, program: programs.get(resumed) ?? pane.program, status: null, pinned: true, focused: pane.focused, seq: 0 }];
    });
  }

  // Saves only the draggable ones shown now, so gone terminals drop out.
  reorder(from, to, draggable) {
    const order = draggable.map((a) => a.address);
    const source = order.indexOf(from);
    const target = order.indexOf(to);
    // Either one unpinned or gone while dragging.
    if (source === -1 || target === -1) return;
    // Taking it out first lands it after `to` moving down and before it moving up.
    order.splice(source, 1);
    order.splice(target, 0, from);
    this.savePinOrder(order);
  }

  savePinOrder(order) {
    this.pinOrder = order;
    localStorage.setItem("pins.order", JSON.stringify(order));
  }

  // No mouse up comes when the release is outside this mod, so a later press ends it.
  endDrag(cx) {
    if (!this.moving) return;
    this.moving = null;
    this.overMove = null;
    cx.notify();
  }

  // A press on a row's button is the button's, it never starts or finishes a drag.
  ownPress(cx) {
    cx.stop_propagation();
    this.endDrag(cx);
  }

  since(a) {
    return this.changed[a.address]?.at ?? 0;
  }

  sortMenu(t) {
    const on = sortOf().id;
    return v_flex()
      .w_full()
      .p(5)
      .bg(t.popover)
      .text_size(12.8)
      .child(div().px(8).pt(4).pb(6).text_size(11).text_color(t.dim).child("Sort agents"))
      .children(SORTS.map((s) => h_flex()
        .id(`sort-${s.id}`)
        .h(31)
        .px(8)
        .gap(9)
        .rounded(7)
        .items_center()
        .text_color(t.foreground)
        .hover((el) => el.bg(t.hover))
        .on_click(() => {
          setShared("agents.sort", s.id);
          closeOverlay(props().overlay);
        })
        .child(svg(`mods/workspace-chrome/${s.icon}.svg`).size(14).flex_none().text_color(t.muted))
        .child(div().flex_1().child(s.label))
        .when(s.id === on, (el) => el.child(svg("mods/workspace-chrome/check.svg").size(14).flex_none().text_color(t.foreground)))));
  }

  peek(addr) {
    run("terminal.peek", { terminal: addr });
  }

  // A `Claude Code` subagent has no terminal, so its row opens a terminal that
  // follows its own transcript through `subagent-view.sh`, one per subagent,
  // found again by its `agents.view` label and removed once it exits. A row
  // labelled without a transcript, or under an agent on another machine, where
  // the transcript and the script are not on this one, shows its parent.
  openSubagent(k, cx) {
    if (!k.transcript || k.parent.includes("/")) return this.peek(k.parent);
    const open = terminals().find((terminal) => terminal.state === "live" && terminal.labels?.["agents.view"] === k.id);
    if (open) return this.peek(open.address);
    if (this.viewing.has(k.id)) return;
    this.viewing.add(k.id);
    cx.spawn(async () => {
      const result = await hc(["run", "--bg", "--json", "--no-parent", "--rm", "--label", `agents.view=${k.id}`,
        "sh", "-c", 'exec bash "$HOME/.config/herdr-app/mods/agents-compact/subagent-view.sh" "$1" "$2" "$3"', "subagent-view", k.transcript, k.kind, k.id]).catch(() => null);
      this.viewing.delete(k.id);
      let address = null;
      try {
        address = JSON.parse(result?.stdout ?? "")?.address;
      } catch {}
      if (result?.code === 0 && address) return this.peek(address);
      console.log(`agents-compact: subagent view for ${k.id} failed: ${result?.stderr ?? "not run"}`);
      this.peek(k.parent);
    });
  }

  // Live sub-agents of `addr`, running `Claude Code` subagents included, depth
  // first, each with the tree lines in front of it.
  tree(all, addr, lead = []) {
    const kids = [
      ...all.filter((k) => k.parent === addr && k.state === "live"),
      ...this.subagents(all, addr),
    ];
    return kids.flatMap((k, i) => {
      const last = i === kids.length - 1;
      return [
        { t: k, lines: [...lead, last ? "└" : "├"] },
        ...this.tree(all, k.address, [...lead, last ? "" : "│"]),
      ];
    });
  }

  // A `Claude Code` subagent is not a terminal, so
  // `herdr-application-subagents.sh` keeps each one as a label on its parent.
  subagents(all, addr) {
    if (!this.listed.has(addr)) return [];
    const labels = all.find((k) => k.address === addr)?.labels ?? {};
    return Object.entries(labels).flatMap(([key, value]) => {
      const [, kind, id] = SUBAGENT_LABEL.exec(key) ?? [];
      if (!id) return [];
      try {
        const { type, description, since, transcript } = JSON.parse(value);
        const name = [type, description].filter(Boolean).join(" · ");
        return [{
          address: `${addr}/subagent/${id}`, parent: addr, subagent: true,
          state: "live", status: "working", name, since: Number(since) || 0,
          kind, id, transcript: typeof transcript === "string" ? transcript : null,
        }];
      } catch {
        return [];
      }
    }).sort((x, y) => x.since - y.since);
  }

  subRow(t, s, shown) {
    const k = s.t;
    const st = kidStatus(k, this.listed);
    const pic = icon(k.program, 14, t.foreground);
    const on = k.address === shown;
    return h_flex()
      .id(`sub-${k.address}`)
      .pl(39)
      .pr(8)
      .rounded(8)
      .h(26)
      .flex_none()
      .gap(0)
      .items_center()
      .text_size(12.5)
      .when(on, (el) => el.bg(t.raised))
      .hover((s) => s.bg(t.hover))
      .on_click((_e, cx) => (k.subagent ? this.openSubagent(k, cx) : this.peek(k.address)))
      .children(s.lines.map(l => div().self_start().mt(-4).w(9).h(17).mr(4).flex_none()
        .when(Boolean(l), el => el.border_l(1.5).border_color(t.input))
        .when(l === "└" || l === "├", el => el.border_b(1.5).rounded_bl(6))))
      .when(Boolean(pic), el => el.child(div().mr(8).child(pic)))
      .child(div().flex_1().truncate().text_color(on ? t.foreground : t.muted).child(k.name || k.template || k.program?.name || k.address))
      .child(this.status(t, { status: st }));
  }

  // Still marks, one width, so a status change never moves anything around it.
  status(t, a) {
    const color = t[a.status] ?? t.dim;
    if (a.status === "working") return div().size(7).mx(3).flex_none().rounded(4).bg(t.working);
    // A halo sets needs you apart from done, the row's name turns red as well.
    if (a.status === "blocked") return div().size(13).flex_none().rounded(7).bg(t.blocked + "38").flex().items_center().justify_center()
      .child(div().size(7).rounded(4).bg(t.blocked));
    // Idle: a ring; done: a dot.
    if (a.status === "idle") return div().size(7).mx(3).flex_none().rounded(4).border(1.5).border_color(t.idle ?? t.dim);
    return div().size(7).mx(3).flex_none().rounded(4).bg(a.status === "done" ? color : t.dim + "00");
  }

  render(cx) {
    const t = theme();
    if (props()?.sortMenu) return this.sortMenu(t);
    const collapsed = narrow();
    const sort = sortOf();
    let list = agents();
    this.listed = new Map(list.map((a) => [a.address, a.status]));
    const all = terminals();
    this.migratePins(all);
    const shown = focused()?.agent;
    const now = Date.now();
    this.track(list, now);
    // Fixed order: one list without headers, a status change never moves a row.
    const byPriority = sort.id === "priority";
    // Ones never dragged go after the dragged ones, in the app's order.
    const placeOf = (a) => {
      const index = this.pinOrder.indexOf(a.address);
      return index === -1 ? this.pinOrder.length : index;
    };
    const labels = new Map(all.map((terminal) => [terminal.address, terminal.labels]));
    this.settleHolds(labels);
    // Pinned and held are one or the other, a pinned row's hold label, left by an
    // older version, is ignored here and cleared by the next pin or hold click.
    const labelHeld = (a) => this.isHeld(a.address, labels);
    const heldOf = (a) => !a.pinned && labelHeld(a);
    let pinned = [], held = [], rest = [], zoneOf = null;
    if (byPriority) {
      // Pinned on top and held at the bottom, each part in the order its rows are dragged into.
      const sorted = [...list, ...this.offlinePins(all, list)].sort((x, y) => placeOf(x) - placeOf(y));
      pinned = sorted.filter((a) => a.pinned);
      held = sorted.filter((a) => !a.pinned && heldOf(a));
      rest = sorted.filter((a) => !a.pinned && !held.includes(a));
      list = [...pinned, ...rest, ...held];
      zoneOf = (x) => (x.pinned ? "pinned" : heldOf(x) ? "held" : "rest");
      setAgentOrder(list.filter((a) => this.listed.has(a.address)).map((a) => a.address));
    } else {
      pinned = list.filter((a) => a.pinned).sort((x, y) => placeOf(x) - placeOf(y));
      held = list.filter((a) => !a.pinned && heldOf(a));
      rest = list.filter((a) => !a.pinned && !held.includes(a));
      setAgentOrder([...pinned, ...rest, ...held].map((a) => a.address));
      // Added after the order, agent.next and agent.prev only move between agents.
      // Sorted again so an unreported one keeps its dragged place too.
      pinned.push(...this.offlinePins(all, list));
      pinned.sort((x, y) => placeOf(x) - placeOf(y));
      list = [...pinned, ...rest, ...held];
    }
    // The rows a drag can move: all of them in Fixed order, the pinned ones otherwise.
    const draggable = byPriority ? list : pinned;

    const withKids = (a, i) => {
      const subs = collapsed ? [] : this.tree(all, a.address);
      const r = row(a, i, subs);
      if (!this.opened.has(a.address)) return [r];
      return [r, ...subs.map((s) => this.subRow(t, s, shown))];
    };

    // The fold chevron; folded, the count too, in blue so it never reads as the
    // row's yellow working dot, red when a subagent needs you.
    const fold = (a, subs) => {
      const sts = subs.map((s) => kidStatus(s.t, this.listed));
      const top = sts.reduce((m, s) => ((RANK[s] ?? 0) > (RANK[m] ?? 0) ? s : m), null);
      const open = this.opened.has(a.address);
      return div()
        .id(`fold-${a.address}`)
        .on_mouse_down("left", (_e, cx) => this.ownPress(cx))
        .h(18)
        .px(3)
        .gap(3)
        .flex()
        .items_center()
        .rounded(4)
        .text_size(11)
        .text_color(open ? t.dim : top === "blocked" ? t.blocked : t.ansi4)
        .cursor_pointer()
        .hover((s) => s.bg(t.hover).text_color(t.foreground))
        .on_click((_e, cx) => {
          cx.stop_propagation();
          open ? this.opened.delete(a.address) : this.opened.add(a.address);
          cx.notify();
        })
        .child(svg(`mods/workspace-chrome/chevron-${open ? "down" : "right"}.svg`).size(11).flex_none())
        .when(!open, (el) => el.child(String(subs.length)));
    };

    // A row reads "space \u00b7 detail": the detail is a tab someone named or the
    // agent's own title, never an automatic tab number unless two rows would
    // otherwise read the same.
    const tabs = spaces().flatMap(s => s.tabs);
    // The agent's own title is the task it works on. It wins over a tab name that
    // is only `folder \u00b7 program`, the automatic one, which says nothing the
    // space does not. A tab named like its space is kept, `herdr-application-title.sh`
    // names a session after its space on purpose, so a row reads the same every time.
    const task = (a) => {
      const own = clean(a.title);
      const telling = own && own !== a.program?.name && !/^[~/]|^[A-Za-z]:\\/.test(own) && !own.includes("@") && own.toLowerCase() !== a.program?.key;
      return telling ? own : null;
    };
    const label = (a) => {
      const tab = tabs.find(tab => tab.id === a.tab);
      const shown = tab ? title(tab, lead(tab)) : a.title || a.program?.name || "";
      const automatic = shown.endsWith(` \u00b7 ${a.program?.name}`);
      return automatic ? task(a) ?? shown : shown;
    };
    const detail = new Map(list.map(a => [a.address, /^\d+$/.test(label(a)) ? null : label(a)]));
    const seen = {};
    for (const a of list) { const k = `${a.space_name}\u0000${detail.get(a.address) ?? ""}`; seen[k] = (seen[k] ?? 0) + 1; }
    for (const a of list) {
      if (detail.get(a.address) == null && seen[`${a.space_name}\u0000`] > 1) detail.set(a.address, label(a));
    }

    const row = (a, i, subs = []) => {
      const pic = icon(a.program, 16, t.foreground);
      const more = ((d) => (d === a.space_name || d?.endsWith(" · Claude Code") ? null : d))(detail.get(a.address));
      // An agent on another machine (`vps/t7`) says which.
      const machine = a.address.includes("/") ? a.address.split("/")[0] : null;
      if (collapsed) {
        return h_flex()
          .id(`ag-${a.address}`)
          .h(26)
          .px(8)
          .flex_none()
          .items_center()
          .gap(4)
          .hover((s) => s.bg(t.hover))
          .on_click(() => run("pane.focus", { pane: a.pane }))
          .child(div().flex_1().min_w(0).whitespace_nowrap().text_right().text_color(t.muted).child(String(i + 1)))
          .child(h_flex().w(14).flex_none().items_center().justify_center().child(this.status(t, a)));
      }
      const when = this.since(a);
      const isPinned = a.pinned;
      const isHeld = byPriority ? heldOf(a) : held.includes(a);
      const idle = (a.status === "idle" || a.status === null || isHeld) && !a.focused;
      const canDrag = draggable.includes(a);
      const hovered = this.hovered === a.address;
      // The buttons are 13 wide plus 2 of padding on each side.
      const column = (show, button) => div().w(17).flex_none().when(show, (el) => el.child(button));
      const pin = div()
        .id(`pin-${a.address}`)
        .flex_none()
        .p(2)
        .rounded(4)
        .text_color(byPriority && isPinned ? t.foreground : t.dim)
        .cursor_pointer()
        .hover((s) => s.bg(t.hover).text_color(t.foreground))
        .tooltip(isPinned ? "Unpin" : "Pin to the top")
        .on_mouse_down("left", (_e, cx) => this.ownPress(cx))
        .on_click((_e, cx) => {
          cx.stop_propagation();
          run("terminal.pin", { terminal: a.address, pinned: !isPinned });
          if (labelHeld(a)) this.setHold(a.address, false, cx);
          // Pinned again later, it goes after the dragged ones, not back to its old place.
          if (!byPriority && isPinned && this.pinOrder.includes(a.address)) this.savePinOrder(this.pinOrder.filter((address) => address !== a.address));
          // The row moves away from under the pointer, and no hover-out comes.
          this.hovered = null;
          cx.notify();
        })
        // In Fixed order the pin stays a pin, it marks the row, a click unpins.
        .child(svg(`mods/workspace-chrome/${isPinned && !byPriority ? "pin-off" : "pin"}.svg`).size(13));
      const hold = div()
        .id(`hold-${a.address}`)
        .flex_none()
        .p(2)
        .rounded(4)
        .text_color(isHeld ? t.foreground : t.dim)
        .cursor_pointer()
        .hover((s) => s.bg(t.hover).text_color(t.foreground))
        .tooltip(isHeld ? "Release" : "Hold until further notice")
        .on_mouse_down("left", (_e, cx) => this.ownPress(cx))
        .on_click((_e, cx) => {
          cx.stop_propagation();
          this.setHold(a.address, !isHeld, cx);
          // Held, a pinned row leaves Pinned, as when it is dropped among held rows.
          if (!isHeld && isPinned) {
            run("terminal.pin", { terminal: a.address, pinned: false });
            if (this.pinOrder.includes(a.address)) this.savePinOrder(this.pinOrder.filter((address) => address !== a.address));
          }
          this.hovered = null;
          cx.notify();
        })
        .child(svg("mods/agents-compact/hand.svg").size(13));
      // Under a space header the space goes without saying; an automatic tab number says nothing.
      // Without a space header above (priority, pinned) the row still shows only the
      // conversation's name, the space only when it has none, the sidebar already lists it.
      const full = byPriority || isPinned || isHeld;
      // An agent dragged over this one: a line where it would go, as for space folders.
      const moving = this.moving;
      const aimed = canDrag && moving && moving.address !== a.address && this.overMove === a.address;
      // A bare tab number only tells two agents of one space apart, so it keeps the space beside it.
      const name = full && /^\d+$/.test(more ?? "") ? `${a.space_name} · ${more}`
        : more || (full ? a.space_name || label(a) : /^\d+$/.test(label(a)) ? a.program?.name || label(a) : label(a));
      return h_flex()
        .id(`ag-${a.address}`)
        .px(8)
        .min_h(30)
        .py(6)
        .flex_none()
        .rounded(8)
        .items_center()
        .gap(9)
        .tooltip(name)
        .when(a.focused, (el) => el.bg(t.selected))
        .cursor_pointer()
        .hover((s) => s.bg(t.hover))
        .on_hover((on, cx) => {
          if (on) this.hovered = a.address;
          else if (this.hovered === a.address) this.hovered = null;
          cx.notify();
        })
        .on_click(() => run("pane.focus", { pane: a.pane }))
        .when(canDrag, (el) => el
          .relative()
          .when(Boolean(moving) && moving.address === a.address && this.overMove !== a.address, (el) => el.opacity(0.5))
          .when(Boolean(aimed), (el) => el.child(div().absolute().left(0).right(0).h(2).bg(t.accent)
            .when(moving.index < i, (line) => line.bottom(0)).when(moving.index > i, (line) => line.top(0))))
          .on_mouse_down("left", () => { this.moving = { address: a.address, index: i }; this.overMove = a.address; })
          .on_mouse_move((_e, cx) => {
            if (this.moving && this.overMove !== a.address) { this.overMove = a.address; cx.notify(); }
          })
          .on_mouse_up("left", (_e, cx) => {
            if (this.moving && this.moving.address !== a.address && this.overMove === a.address) {
              // Dropped among pinned or held rows, it becomes one, dropped in the middle, it stops
              // being either. A pinned row dropped among held ones is unpinned and held,
              // a held row dropped among pinned ones is released and pinned.
              const dragged = zoneOf && list.find((x) => x.address === this.moving.address);
              const to = zoneOf?.(a);
              if (dragged && zoneOf(dragged) !== to) {
                if (dragged.pinned !== (to === "pinned")) run("terminal.pin", { terminal: dragged.address, pinned: to === "pinned" });
                if (labelHeld(dragged) !== (to === "held")) this.setHold(dragged.address, to === "held", cx);
              }
              this.reorder(this.moving.address, a.address, draggable);
            }
            this.endDrag(cx);
          }))
        .when(Boolean(pic), el => el.child(div().id(`agent-fold-${a.address}`)
          .when(subs.length > 0, el => el.on_mouse_down("left", (_e, cx) => this.ownPress(cx)).on_click((_e, cx) => {
            cx.stop_propagation();
            this.opened.has(a.address) ? this.opened.delete(a.address) : this.opened.add(a.address);
            cx.notify();
          })).child(pic)))
        .child(h_flex().flex_1().min_w(0).gap(5).items_center()
          // Wraps instead of cutting, the app ellipsizes a clipped name even
          // when it never shrinks, the tooltip covers a single unbreakable word.
          .child(div().min_w(0).whitespace_normal().text_color(a.status === "blocked" ? t.blocked : idle ? t.muted : t.foreground).child(name))
          // Only where it answers something: how long a blocked one waited, in red, and how long a
          // working one ran. Minutes at most, redrawn every 30 seconds, so it changes once a minute.
          .when(Boolean(when) && !isHeld && (a.status === "working" || a.status === "blocked"), el => el.child(div().flex_none()
            .text_color(a.status === "blocked" ? t.blocked : t.dim).child(`(${duration(now - when)})`))))
        .when(Boolean(machine), el => el.child(div().text_size(10).text_color(t.dim).child(machine)))
        .when(subs.length > 0, el => el.child(fold(a, subs)))
        // The palm, the pin and the status mark each keep a column of a fixed width at the end,
        // reserved on every row, so they line up and a hover only fills an empty one. Without
        // groups, the palm and pin stay on a held or pinned row as its marks, a click undoes them.
        .child(column(byPriority ? isHeld || hovered : hovered && !isPinned, hold))
        .child(column((byPriority && isPinned) || hovered, pin))
        .child(h_flex().w(14).flex_none().items_center().justify_center().child(this.status(t, a)));
    };

    // Groups in list order: spaces (grouped) or priority sections. Agents of a
    // space are next to each other in agents(), so neighbours make a group.
    // Pinned and Hold get their own tone, so neither reads as the gray Idle section.
    const groups = pinned.length ? [{ id: "pinned", label: "Pinned", status: null, tone: t.accent, members: pinned }] : [];
    for (const a of rest) {
      const id = byPriority ? "agents" : `sp-${a.space}`;
      if (groups.at(-1)?.id === id) groups.at(-1).members.push(a);
      else groups.push({ id, label: byPriority ? "Agents" : a.space_name || "", status: null, members: [a] });
    }
    // Last, a held agent waits on someone else, so it never pushes active ones down.
    if (held.length) groups.push({ id: "hold", label: "Hold", status: null, tone: t.ansi6, members: held });

    // A group's header; it folds the group. Folded, it says how many and the most urgent state.
    const header = (g) => {
      const open = !this.folded.has(g.id);
      const top = g.members.reduce((m, a) => ((RANK[a.status] ?? 0) > (RANK[m] ?? 0) ? a.status : m), null);
      // Needs you is counted here, its rows stay where they are.
      const need = g.members.filter((a) => a.status === "blocked").length;
      return h_flex()
        .id(g.id)
        .px(8)
        .pt(8)
        .h(30)
        .flex_none()
        .gap(6)
        .items_center()
        .text_size(11)
        .font_medium()
        .cursor_pointer()
        .hover((s) => s.text_color(t.foreground))
        .on_click((_e, cx) => {
          open ? this.folded.add(g.id) : this.folded.delete(g.id);
          cx.notify();
        })
        .child(div().truncate().text_color(g.tone ?? t[g.status] ?? t.dim).child(g.label))
        .when(byPriority || !open, (el) => el.child(div().text_color(t.dim).child(String(g.members.length))))
        .child(div().flex_1())
        .when(need > 0, (el) => el.child(div().text_color(t.blocked).child(`${need} need you`)))
        .when(!open, (el) => el
          .when(top && top !== "idle" && top !== "blocked", (el) => el.child(this.status(t, { status: top })))
          .child(svg("mods/workspace-chrome/chevron-right.svg").size(11).flex_none().text_color(t.dim)));
    };
    // A line in the color of the old Pinned or Hold header, where that header was.
    const divider = (id, color) => div().id(id).flex_none().h(1).mx(8).my(4).bg(color);
    const rows = collapsed ? list.flatMap(withKids)
      : byPriority ? list.flatMap((a, i) => [
        ...(held.length && a === held[0] && i > 0 ? [divider("hold-divider", t.ansi6)] : []),
        ...withKids(a, i),
        ...(pinned.length && a === pinned[pinned.length - 1] && i < list.length - 1 ? [divider("pinned-divider", t.accent)] : []),
      ])
      : groups.flatMap((g) => [header(g), ...(this.folded.has(g.id) ? [] : g.members.flatMap(withKids))]);
    const heldBelow = byPriority && !collapsed ? held.length : 0;
    // Sizes from the last layout, zero before the first, which reads as at the end.
    const atEnd = this.scroll.offset().y + this.scroll.viewport_size().height >= this.scroll.content_size().height - 1;

    return v_flex()
      .size_full()
      .min_h(0)
      .bg(t.chrome)
      .border_t(1)
      .border_color(t.border)
      .text_size(13)
      // Released anywhere but on a pinned agent, or a press elsewhere after a
      // release outside this mod: the drag is dropped.
      .on_mouse_up("left", (_e, cx) => this.endDrag(cx))
      .on_mouse_down_out((_e, cx) => this.endDrag(cx))
      .when(!collapsed, (el) =>
        el.child(
          h_flex()
            .px(16)
            .h(41)
            .pt(14)
            .pb(5)
            .flex_none()
            .items_center()
            .justify_between()
            .child(div().text_size(11.5).font_medium().text_color(t.dim).child("Agents"))
            .child(
              div()
                .id("ag-sort")
                .text_size(11)
                .text_color(t.dim)
                .hover((s) => s.text_color(t.foreground))
                .on_click(() => openOverlay({ mod: "agents-compact", kind: "popup", width: 200, height: 140, props: { sortMenu: true } }))
                .tooltip(`Sort agents: ${sort.label}`)
                .child(svg(`mods/workspace-chrome/${sort.icon}.svg`).size(14)),
            ),
        ),
      )
      .when(list.length === 0 && !collapsed, (el) =>
        el.child(div().px(12).text_size(12).text_color(t.dim).child("No agent status yet. Agents show up here when they report their status. Older versions and agents inside tmux may not.")),
      )
      .child(v_flex().id("ag-list").flex_1().min_h(0).px(collapsed ? 0 : 8).overflow_y_scrollbar().mode("always").track_scroll(this.scroll)
        // Redrawn on scroll, so the held count below knows whether the end is in view.
        .when(heldBelow > 0, (el) => el.on_scroll_wheel((_e, cx) => cx.notify()))
        .children(rows))
      // Held rows sit at the end, so while the end is out of view a cyan line says how many.
      .when(heldBelow > 0 && !atEnd, (el) => el.child(h_flex()
        .id("held-below")
        .flex_none()
        .mx(8)
        .px(8)
        .h(24)
        .gap(6)
        .items_center()
        .border_t(1)
        .border_color(t.ansi6)
        .text_size(11)
        .text_color(t.ansi6)
        .cursor_pointer()
        .hover((s) => s.text_color(t.foreground))
        .on_click((_e, cx) => { this.scroll.scroll_to_item(rows.length - 1); cx.notify(); })
        .child(svg("mods/agents-compact/hand.svg").size(11).flex_none())
        .child(`${heldBelow} held below`)))
      .when(collapsed, (el) =>
        el.child(
          h_flex()
            .h(28)
            .items_center()
            .justify_center()
            .child(
              div()
                .id("collapse")
                .text_size(13)
                .text_color(t.dim)
                .hover((s) => s.text_color(t.foreground))
                .on_click(toggleSidebar)
                .child("»"),
            ),
        ),
      );
  }
}
