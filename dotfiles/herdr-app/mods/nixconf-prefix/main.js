// Adapted from Herdr's tmux-prefix example, Apache-2.0:
// https://github.com/herdrdev/herdr-layout-examples/tree/main/tmux-prefix
// Bindings follow this checkout's dotfiles/herdr/config.toml.
import { View, div } from "gpui-kit";
import { v_flex, h_flex } from "gpui-base";
import { agents, closeOverlay, focused, hc, nextCommand, panes, props, run, theme } from "herdr";

// The old TUI's plugin pickers do not speak to core. The app's built-in
// picker is a searchable fallback for spaces, tabs and agents.
const PICKER = ["mod.open", { name: "picker" }];
const BINDINGS = [
  ["c", "New tab", "tab.new"],
  ["v", "Split right", "pane.split", { direction: "right" }],
  ["-", "Split down", "pane.split", { direction: "down" }],
  ["x", "Close pane", "pane.close"],
  ["X", "Close tab", "tab.close"],
  ["z", "Zoom pane", "pane.zoom"],
  ["h", "Focus left", "pane.go", { direction: "left" }],
  ["j", "Focus down", "pane.go", { direction: "down" }],
  ["k", "Focus up", "pane.go", { direction: "up" }],
  ["l", "Focus right", "pane.go", { direction: "right" }],
  ["H", "Swap left", "pane.swap", { direction: "left" }],
  ["J", "Swap down", "pane.swap", { direction: "down" }],
  ["K", "Swap up", "pane.swap", { direction: "up" }],
  ["L", "Swap right", "pane.swap", { direction: "right" }],
  ["n", "Next tab", "tab.next"],
  ["p", "Previous tab", "tab.prev"],
  ["T", "Rename tab", "tab.rename"],
  ["N", "New space", "space.new"],
  ["W", "Rename space", "space.rename"],
  ["D", "Close space", "space.close"],
  ["o", "Next space", "space.next"],
  ["P", "Previous space", "space.prev"],
  ["alt+n", "Next agent", "agent.next"],
  ["alt+p", "Previous agent", "agent.prev"],
  ["b", "Toggle sidebar", "layout.toggle", { id: "sidebar" }],
  ["s", "Settings", "app.settings"],
  ["q", "Close window", "window.close"],
  ["w", "Find a space", ...PICKER],
  ["t", "Find a tab", ...PICKER],
  ["a", "Find an agent", ...PICKER],
  ["g", "Go to", ...PICKER],
  ["f", "Find a space or tab", ...PICKER],
  ["O", "Open a project", ...PICKER],
  ["ctrl+w", "Find a space", ...PICKER],
  ["ctrl+g", "Go to", ...PICKER],
  ...Array.from({ length: 9 }, (_, i) => [String(i + 1), `Tab ${i + 1}`, "tab.select", { index: i + 1 }]),
];
const SHIFT_DIGITS = "!@#$%^&*(";

function eventKey(e) {
  const m = e.modifiers ?? {};
  if (m.platform) return null;
  const key = e.key_char ?? (m.shift && e.key.length === 1 ? e.key.toUpperCase() : e.key);
  if (m.control) return !m.alt && !m.shift ? `ctrl+${e.key}` : null;
  if (m.alt) return !m.shift ? `alt+${e.key}` : null;
  if (e.key === "tab") return m.shift ? "shift+tab" : "tab";
  if (m.shift) {
    const physical = /^[1-9]$/.test(e.key) ? e.key : String(SHIFT_DIGITS.indexOf(key) + 1);
    if (/^[1-9]$/.test(physical)) return `shift+${physical}`;
  }
  return key;
}

export default class NixconfPrefix extends View {
  init(_props, cx) {
    this.handle = cx.focus_handle();
    this.handle.focus();
    this.all = false;
    cx.spawn(async (cx) => {
      for (;;) {
        const command = await nextCommand();
        if (command === "send-prefix") this.sendPrefix(cx);
        else if (/^agent-[1-9]$/.test(command)) this.selectAgent(Number(command.slice(-1)));
      }
    });
  }

  dismiss() {
    closeOverlay(props().overlay);
  }

  sendPrefix(cx) {
    const terminal = focused()?.terminal;
    if (terminal) {
      // Start before dismissing the view, as in the upstream example.
      const pending = hc(["keys", terminal, "ctrl+e"]);
      cx.spawn(async () => {
        try {
          const result = await pending;
          if (result.code !== 0) console.log(`nixconf-prefix: ${result.stderr}`);
        } catch (error) {
          console.log(`nixconf-prefix: ${error}`);
        }
      });
    }
    this.dismiss();
  }

  selectAgent(index) {
    const agent = agents()[index - 1];
    this.dismiss();
    if (agent) run("agent.focus", { terminal: agent.address });
  }

  cyclePane(step) {
    const current = focused();
    const list = panes().filter((pane) => pane.tab === current?.tab);
    const index = list.findIndex((pane) => pane.pane === current?.pane);
    this.dismiss();
    if (index >= 0 && list.length > 1) run("pane.focus", { pane: list[(index + step + list.length) % list.length].pane });
  }

  key(e, cx) {
    cx.stop_propagation();
    if (e.key === "escape") return this.dismiss();
    const key = eventKey(e);
    if (key === "ctrl+e") return this.sendPrefix(cx);
    if (key === "?") {
      this.all = !this.all;
      cx.notify();
      return;
    }
    if (key === "tab" || key === "shift+tab") return this.cyclePane(key === "tab" ? 1 : -1);
    if (/^shift\+[1-9]$/.test(key ?? "")) {
      this.dismiss();
      return run("space.select", { index: Number(key.slice(-1)) });
    }
    if (/^alt\+[1-9]$/.test(key ?? "")) return this.selectAgent(Number(key.slice(-1)));
    const binding = BINDINGS.find(([trigger]) => trigger === key);
    this.dismiss();
    if (binding) run(binding[2], binding[3] ?? {});
  }

  render() {
    const t = theme();
    const rows = this.all ? BINDINGS : BINDINGS.filter(([key]) => !/^\d$/.test(key));
    return v_flex().id("nixconf-prefix").track_focus(this.handle)
      .on_key_down((e, cx) => this.key(e, cx))
      .p(14).gap(8).bg(t.popover).text_color(t.foreground).text_size(12)
      .child(h_flex().justify_between()
        .child(div().font_semibold().child("Ctrl+E · waiting for a key"))
        .child(div().text_color(t.muted).child("Esc cancel · Ctrl+E sends prefix")))
      .child(v_flex().h(320).min_h(0).overflow_y_scrollbar().children(rows.map(([key, label]) =>
        h_flex().h(20).flex_none().items_center().gap(12)
          .child(div().w(74).text_color(t.accent).child(key))
          .child(div().flex_1().child(label)))))
      .child(div().text_color(t.muted).child("1–9 tabs · Shift+1–9 spaces · Alt+1–9 agents · ? all"));
  }
}
