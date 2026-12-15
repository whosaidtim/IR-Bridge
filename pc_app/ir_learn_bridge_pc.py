#!/usr/bin/env python3
"""IR Learn Bridge - PC counterpart.

Direct USB link (no SD card): Flipper app sends one text line per learned
signal over USB-CDC; this tool shows it immediately, lets you name it,
group it into remotes, re-send it through the Flipper and export .ir files.

Stdlib only (termios on Linux). Linux permission: user must be in group
'dialout' (sudo usermod -aG dialout $USER, then re-login / replug).

Usage:
  python3 ir_learn_bridge_pc.py                 # GUI, auto-detect Flipper
  python3 ir_learn_bridge_pc.py --port /dev/ttyACM1
  python3 ir_learn_bridge_pc.py --headless --port <pty>   # for tests
"""
import argparse, glob, json, os, re, sys, termios, threading, time

PROTOCOL_LINE = "IRLEARN1"

# ---------------- serial (stdlib) ----------------
class Serial:
    def __init__(self, path):
        self.path = path
        self.fd = os.open(path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
        a = termios.tcgetattr(self.fd)
        a[0] = a[1] = a[3] = 0
        a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
        a[4] = a[5] = termios.B115200
        termios.tcsetattr(self.fd, termios.TCSANOW, a)
    def write_line(self, s):
        os.write(self.fd, (s.rstrip("\r\n") + "\r\n").encode())
    def close(self):
        try: os.close(self.fd)
        except OSError: pass

def find_flipper_ports():
    ports = sorted(glob.glob("/dev/serial/by-id/*Roudiko*")) or \
            sorted(glob.glob("/dev/ttyACM*")) + sorted(glob.glob("/dev/ttyUSB*"))
    return ports

def probe(port, timeout=1.0):
    try:
        s = Serial(port)
    except (OSError, PermissionError) as e:
        return None, f"offnen fehlgeschlagen: {e}"
    try:
        s.write_line("PING")
        buf, end = b"", time.time() + timeout
        while time.time() < end:
            try:
                d = os.read(s.fd, 256)
                if d: buf += d
                if PROTOCOL_LINE.encode() in buf: break
            except BlockingIOError:
                time.sleep(0.05)
        if PROTOCOL_LINE.encode() in buf: return s, ""
        return None, "kein IRLEARN1 (evtl. CLI-Port statt App-Port, oder App nicht gestartet)"
    finally:
        if s and b"IRLEARN1" not in buf: s.close()

# ---------------- model ----------------
class Signal:
    def __init__(self, line):
        self.raw_line = line; self.repeat = False
        self.kind = "raw"; self.proto = ""; self.addr = 0; self.cmd = 0; self.timings = []
        m = re.search(r"proto=(\S+) addr=0x([0-9A-Fa-f]+) cmd=0x([0-9A-Fa-f]+)", line)
        if m:
            self.kind = "decoded"; self.proto = m.group(1)
            self.addr = int(m.group(2), 16); self.cmd = int(m.group(3), 16)
        else:
            m = re.search(r"timings=([\d,]+)", line)
            if m: self.timings = [int(x) for x in m.group(1).split(",") if x]
        m = re.search(r"repeat=(\d)", line)
        if m: self.repeat = m.group(1) == "1"
    def suggest_name(self):
        return f"{self.proto} {self.addr:04X}/{self.cmd:04X}" if self.kind == "decoded" else "Rohsignal"
    def send_line(self):
        if self.kind == "decoded":
            return f"SEND {self.proto} {self.addr:X} {self.cmd:X}"
        return "SENDRAW " + ",".join(str(t) for t in self.timings)
    @staticmethod
    def _bytes_le(v):
        return " ".join(f"{(v >> (8*i)) & 0xFF:02X}" for i in range(4))
    def to_ir_block(self, name):
        if self.kind == "decoded":
            return (f"name: {name}\ntype: parsed\nprotocol: {self.proto}\n"
                    f"address: {self._bytes_le(self.addr)}\ncommand: {self._bytes_le(self.cmd)}\n")
        data = " ".join(str(t) for t in self.timings)
        return (f"name: {name}\ntype: raw\nfrequency: 38000\nduty_cycle: 0.33\n"
                f"data: {data}\n")

class Project:
    def __init__(self, path):
        self.path = path
        self.remotes = {}   # remote -> {signal_name: Signal}
        if os.path.exists(path):
            try:
                for rn, sigs in json.load(open(path)).get("remotes", {}).items():
                    self.remotes[rn] = {}
                    for n, d in sigs.items():
                        s = Signal.__new__(Signal); s.__dict__.update(d); self.remotes[rn][n] = s
            except Exception: pass
    def save(self):
        data = {"remotes": {r: {n: vars(s) for n, s in sigs.items()} for r, sigs in self.remotes.items()}}
        json.dump(data, open(self.path, "w"), indent=1)
    def export_ir(self, remote, out):
        with open(out, "w") as f:
            f.write("Filetype: IR signals file\nVersion: 1\n# \n")
            for name, s in self.remotes.get(remote, {}).items():
                f.write(s.to_ir_block(name) + "# \n")

# ---------------- headless (tests / scripts) ----------------
def run_headless(port):
    ser = Serial(port); ser.write_line("PING")
    last, last_t = None, 0.0
    buf = ""
    proj = Project("remotes.json")
    try:
        while True:
            try: chunk = os.read(ser.fd, 512).decode(errors="replace")
            except BlockingIOError: time.sleep(0.05); continue
            buf += chunk
            while "\n" in buf:
                line, buf = buf.split("\n", 1); line = line.strip()
                if not line: continue
                print(line, flush=True)
                if line.startswith("LEARNED"):
                    sig = Signal(line)
                    key = (sig.kind, sig.proto, sig.addr, sig.cmd, tuple(sig.timings))
                    if key == last and time.time() - last_t < 0.4: continue  # repeat frame
                    last, last_t = key, time.time()
                    remote = proj.remotes.setdefault("TV", {})
                    remote[sig.suggest_name()] = sig; proj.save()
    except KeyboardInterrupt:
        pass
    finally:
        ser.close()

# ---------------- GUI (GTK4 / libadwaita, Material You colours) ----------------
def run_gui(port_arg):
    import gi
    gi.require_version("Gtk", "4.0")
    gi.require_version("Adw", "1")
    from gi.repository import Gtk, Adw, GLib, Gdk, Gio

    proj_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "remotes.json")
    proj = Project(proj_path)

    CSS = """
    window { background: #FEF7FF; }
    .sidebar { background: #F3EDF7; }
    .card { background: #FFFFFF; border-radius: 12px; }
    button { border-radius: 9px; padding: 9px 16px; font-weight: 600; }
    button.suggested-action { background: #6750A4; color: #FFFFFF; }
    button.suggested-action:hover { background: #7F67BE; }
    button.neutral { background: #E8DEF8; color: #1D192B; }
    button.neutral:hover { background: #DCCFF5; }
    button.destructive-action { background: #F9DEDC; color: #B3261E; }
    button.nav { background: transparent; color: #1D192B; border-radius: 9px; }
    button.nav.active { background: #6750A4; color: #FFFFFF; }
    button.nav:hover { background: #E8DEF8; }
    button.nav.active:hover { background: #7F67BE; }
    entry, combobox button { border-radius: 9px; }
    treeview { font-size: 11pt; }
    treeview:selected { background: #E8DEF8; color: #1D192B; }
    .logview { background: #1D192B; color: #A7F3A0; font-family: "DejaVu Sans Mono"; font-size: 9pt; }
    .title1 { font-size: 20pt; font-weight: 800; color: #1D192B; }
    .subtitle { color: #625B71; font-size: 10.5pt; }
    .statustext { color: #9A6B00; font-weight: 700; }
    .statustext-ok { color: #1B7A43; font-weight: 700; }
    entry { background: #FFFFFF; color: #1D192B; border: 1px solid #CAC4D0; padding: 7px 10px; }
    entry:focus { border-color: #6750A4; }
    treeview { background: #FFFFFF; color: #1D192B; }
    """
    DARK_CSS = """
    window, .sidebar { background: #141218; }
    .card { background: #211F26; }
    .title1 { color: #E6E0E9; }
    .subtitle { color: #A79FB0; }
    button.suggested-action { background: #D0BCFF; color: #381E72; }
    button.suggested-action:hover { background: #E8DEF8; }
    button.neutral { background: #4A4458; color: #E6E0E9; }
    button.neutral:hover { background: #5C5468; }
    button.nav { color: #E6E0E9; background: transparent; }
    button.nav.active { background: #D0BCFF; color: #381E72; }
    button.nav:hover { background: #332E3D; }
    button.nav.active:hover { background: #E8DEF8; }
    entry { background: #211F26; color: #E6E0E9; border-color: #4A4458; }
    treeview { background: #211F26; color: #E6E0E9; }
    treeview:selected { background: #4A4458; color: #E6E0E9; }
    .statustext { color: #E3B341; }
    .statustext-ok { color: #7BD88A; }
    .logview { background: #0B0A0F; }
    """
    provider = Gtk.CssProvider(); provider.load_from_string(CSS)
    Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

    win = Gtk.ApplicationWindow(title="IR Learn Bridge — Flipper Zero")
    win.set_default_size(1140, 680)
    win.set_size_request(900, 560)
    header = Gtk.HeaderBar()
    header.set_title_widget(Gtk.Label(label="<b>IR Learn Bridge</b>"))
    header.set_show_title_buttons(True)
    dark_switch_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
    dark_switch_box.append(Gtk.Label(label="Dark Mode"))
    dark_sw = Gtk.Switch()
    def _on_dark(_sw, _p):
        if _sw.get_active():
            Adw.StyleManager.get_default().set_color_scheme(Adw.ColorScheme.FORCE_DARK)
            provider.load_from_string(DARK_CSS)
        else:
            Adw.StyleManager.get_default().set_color_scheme(Adw.ColorScheme.FORCE_LIGHT)
            provider.load_from_string(CSS)
    dark_sw.connect("notify::active", _on_dark)
    dark_switch_box.append(dark_sw)
    header.pack_end(dark_switch_box)
    win.set_titlebar(header)

    root = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
    win.set_child(root)

    # ---- sidebar ----
    side = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6, css_classes=["sidebar"])
    side.set_size_request(230, -1)
    logo = Gtk.Label(label="🐬", xalign=0)
    ttl = Gtk.Label(label="IR Learn Bridge", xalign=0, css_classes=["title1"])
    ttl.set_markup('<span size="15000" weight="bold">IR Learn Bridge</span>')
    sub = Gtk.Label(label="Flipper Zero · USB · Momentum", xalign=0, css_classes=["subtitle"])
    for w in (logo, ttl, sub): side.append(w); w.set_margin_start(18)
    logo.set_margin_top(20)
    stack = Gtk.Stack(); stack.set_transition_type(Gtk.StackTransitionType.SLIDE_LEFT_RIGHT)
    nav = {}
    def nav_click(key, btn):
        for k, b in nav.items(): b.remove_css_class("active")
        btn.add_css_class("active"); stack.set_visible_child_name(key)
        if key == "remotes": refresh_remotes_page()
    for key, label in (("learn", "◎  Signale lernen"), ("remotes", "▦  Fernbedienungen"),
                       ("device", "⎓  Gerät & Verbindung"), ("help", "?   Hilfe")):
        b = Gtk.Button(label=label, css_classes=["nav"])
        b.connect("clicked", lambda _b, k=key, btn=b: nav_click(k, btn))
        b.set_margin_start(12); b.set_margin_end(12); b.set_margin_top(3); b.set_margin_bottom(3)
        b.set_halign(Gtk.Align.FILL)
        side.append(b); nav[key] = b
    foot = Gtk.Label(label="Fernbedienung → Flipper → PC\nDirekt per USB, ohne SD-Ablage",
                     xalign=0, css_classes=["subtitle"], wrap=True)
    foot.set_valign(Gtk.Align.END); foot.set_margin_start(18); foot.set_margin_bottom(16)
    side.append(foot)
    root.append(side); root.append(stack)

    def header(page, title, subtitle):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        box.set_margin_start(26); box.set_margin_end(26); box.set_margin_top(20); box.set_margin_bottom(8)
        t = Gtk.Label(label=title, xalign=0, css_classes=["title1"]); box.append(t)
        s = Gtk.Label(label=subtitle, xalign=0, css_classes=["subtitle"], wrap=True); box.append(s)
        page.append(box); return box

    def btn(label, cmd, kind="neutral"):
        b = Gtk.Button(label=label, css_classes=[kind]); b.connect("clicked", lambda _b: cmd()); return b
    def flow_buttons(parent, items):
        f = Gtk.FlowBox(max_children_per_line=6, min_children_per_line=1, selection_mode=Gtk.SelectionMode.NONE)
        f.set_homogeneous(False)
        for label, cmd, kind in items:
            f.append(btn(label, cmd, kind))
        parent.append(f); return f
    def treeview(store_cols, titles):
        store = Gtk.ListStore(*store_cols)
        tv = Gtk.TreeView(model=store)
        for i, t in enumerate(titles):
            r = Gtk.CellRendererText(); c = Gtk.TreeViewColumn(t, r, text=i)
            c.set_expand(True); tv.append_column(c)
        return tv, store
    import gi.repository.GObject as GObject
    STR = GObject.TYPE_STRING

    # ================= LEARN =================
    p = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
    header(p, "Signale lernen", "Taste auf der Fernbedienung drücken — das Signal erscheint sofort in der Tabelle. Name geben, Fernbedienung wählen und übernehmen.")
    status_lbl = Gtk.Label(label="● Suche Flipper per USB …", xalign=0, css_classes=["statustext"])
    status_lbl.set_margin_start(26); status_lbl.set_margin_bottom(10); p.append(status_lbl)
    body = Gtk.Paned.new(Gtk.Orientation.HORIZONTAL)
    body.set_margin_start(26); body.set_margin_end(26); body.set_vexpand(True)
    body.set_wide_handle(True)
    tree, store = treeview([STR] * 5, ["Name", "Protokoll", "Adresse", "Kommando", "Fernbedienung"])
    sc = Gtk.ScrolledWindow(child=tree); sc.set_vexpand(True); sc.set_hexpand(True)
    card = Gtk.Box(css_classes=["card"]); card.append(sc); body.set_start_child(card)
    sc.set_min_content_width(320)
    known = []
    def sel_sig():
        sel = tree.get_selection(); m, it = sel.get_selected()
        return known[sel.get_selected()[1].get_indices()[0]] if it is not None else None
    panel = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8, css_classes=["card"])
    panel.set_size_request(270, -1); panel.set_margin_top(0)
    panel.set_valign(Gtk.Align.START)
    inner = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
    for m in ("margin_start", "margin_end", "margin_top", "margin_bottom"): inner.set_property(m, 18)
    panel.append(inner)
    _t = Gtk.Label(label="Signal bearbeiten", xalign=0); _t.set_markup('<span size="13000" weight="bold" color="#1D192B">Signal bearbeiten</span>'); inner.append(_t)
    inner.append(Gtk.Label(label="NAME", xalign=0, css_classes=["subtitle"]))
    name_entry = Gtk.Entry(); inner.append(name_entry)
    inner.append(Gtk.Label(label="FERNBEDIENUNG", xalign=0, css_classes=["subtitle"]))
    remote_combo = Gtk.ComboBoxText(); remote_combo.set_hexpand(True); inner.append(remote_combo)
    remote_combo.connect("changed", lambda c: None)
    def combo_text(): return remote_combo.get_active_text() or ""
    def refresh_remotes():
        cur = combo_text(); remote_combo.remove_all()
        for r in sorted(proj.remotes) or ["TV"]: remote_combo.append_text(r)
        vals = [remote_combo.get_model()[i][0] for i in range(remote_combo.get_model().iter_n_children(None))]
        remote_combo.set_active(0 if not cur or cur not in vals else vals.index(cur))
    def do_save():
        s = sel_sig()
        if not s: show_info("Bitte zuerst ein Signal in der Tabelle auswählen."); return
        rname = combo_text().strip() or "TV"; pname = name_entry.get_text().strip() or s.suggest_name()
        proj.remotes.setdefault(rname, {})[pname] = s; proj.save(); refresh_remotes()
        idx = known.index(s)
        store[idx] = [pname, s.proto or "RAW", f"{s.addr:04X}" if s.kind == "decoded" else "—",
                      f"{s.cmd:04X}" if s.kind == "decoded" else f"{len(s.timings)} Timings", rname]
        set_status(f"● Gespeichert: „{pname}“ → {rname}", True)
    def do_send_sig(s=None):
        s = s or sel_sig()
        ser = ser_holder.get("ser")
        if not s: return
        if not ser: set_status("● Nicht verbunden — Flipper-App gestartet?", False); return
        try: ser.write_line(s.send_line()); set_status("● Sende über Flipper: " + s.send_line()[:64], True)
        except OSError: set_status("● Senden fehlgeschlagen — Verbindung wird neu aufgebaut …", False)
    def do_export(rname=None):
        rname = rname or combo_text().strip() or "TV"
        if rname not in proj.remotes or not proj.remotes[rname]:
            show_info(f"Noch keine Signale in „{rname}“."); return
        dlg = Gtk.FileChooserNative.new("IR-Datei exportieren", win, Gtk.FileChooserAction.SAVE)
        dlg.set_current_name(f"{rname}.ir")
        def on_resp(_d, resp):
            if resp == Gtk.ResponseType.ACCEPT:
                f = dlg.get_file(); out = f.get_path()
                if out: proj.export_ir(rname, out); set_status(f"● Exportiert: {out}", True)
        dlg.connect("response", on_resp); dlg.show()
    def do_delete_sel():
        s = sel_sig()
        if s: idx = known.index(s); known.pop(idx); store.remove(store.get_iter((idx,)))
    flow_buttons(inner, [("✓  Signal übernehmen", do_save, "suggested-action"),
                         ("➤  Signal senden (Test)", do_send_sig, "neutral"),
                         ("⇩  Als .ir exportieren", lambda: do_export(), "neutral"),
                         ("✕  Auswahl löschen", do_delete_sel, "destructive-action")])
    hint = Gtk.Label(label="Antworten wie SEND_OK stehen im Protokoll unten.", xalign=0, css_classes=["subtitle"], wrap=True)
    inner.append(hint)
    body.set_end_child(panel); body.set_position(620); p.append(body)
    def on_tree_sel(_sel):
        s = sel_sig()
        if s: name_entry.set_text(s.suggest_name())
    tree.get_selection().connect("changed", on_tree_sel)
    logbuf = Gtk.TextBuffer()
    logview = Gtk.TextView(buffer=logbuf, editable=False, css_classes=["logview"])
    logview.set_wrap_mode(Gtk.WrapMode.WORD)
    log_lbl = Gtk.Label(label="PROTOKOLL  (Flipper ↔ PC)", xalign=0, css_classes=["subtitle"])
    log_lbl.set_margin_start(26); log_lbl.set_margin_top(8); p.append(log_lbl)
    log_sc = Gtk.ScrolledWindow(child=logview); log_sc.set_size_request(-1, 110)
    log_sc.set_margin_start(26); log_sc.set_margin_end(26); log_sc.set_margin_bottom(18); p.append(log_sc)
    def logline(t):
        end = logbuf.get_end_iter(); logbuf.insert(end, t + "\n")
        logview.scroll_to_iter(logbuf.get_end_iter(), 0, False, 0, 1.0)
    stack.add_named(p, "learn")

    # ================= REMOTES =================
    p2 = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
    header(p2, "Fernbedienungen", "Gespeicherte Fernbedienungen und ihre Signale. Zum Bearbeiten ein Signal auswählen – umbenennen, senden, duplizieren oder löschen.")
    rem_store = Gtk.ListStore(STR); rem_list = Gtk.ListBox(model=rem_store) if False else Gtk.ListBox()
    rem_list.set_selection_mode(Gtk.SelectionMode.SINGLE)
    rem_sc = Gtk.ScrolledWindow(child=rem_list); rem_sc.set_size_request(-1, 110)
    rem_sc.set_margin_start(26); rem_sc.set_margin_end(26); p2.append(rem_sc)
    rem_tree, rem_sig_store = treeview([STR] * 4, ["Name", "Protokoll", "Adresse", "Kommando"])
    rem_tree_sc = Gtk.ScrolledWindow(child=rem_tree); rem_tree_sc.set_vexpand(True)
    rem_tree_sc.set_margin_start(26); rem_tree_sc.set_margin_end(26); rem_tree_sc.set_margin_top(10); p2.append(rem_tree_sc)
    mgmt = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
    mgmt.set_margin_start(26); mgmt.set_margin_end(26); mgmt.set_margin_bottom(18); mgmt.set_margin_top(10)
    _t2 = Gtk.Label(label="Fernbedienung verwalten", xalign=0); _t2.set_markup('<span size="13000" weight="bold" color="#1D192B">Fernbedienung verwalten</span>'); mgmt.append(_t2)
    erow = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
    new_name = Gtk.Entry(); new_name.set_hexpand(True); new_name.set_placeholder_text("Neuer Name (für Umbenennen / Duplizieren / Signal)")
    erow.append(new_name); mgmt.append(erow)
    def cur_remote():
        r = rem_list.get_selected_row(); return proj["__order"][r.get_index()] if r and "__order" in proj else (sorted(proj.remotes)[r.get_index()] if r else None)
    # simpler: track names list aligned with rows
    proj_order = []
    def cur_remote_name():
        r = rem_list.get_selected_row()
        return proj_order[r.get_index()] if r and r.get_index() < len(proj_order) else None
    def cur_signal_name():
        sel = rem_tree.get_selection(); m, it = sel.get_selected()
        return m[it][0] if it else None
    def refresh_remotes_page():
        while True:
            row = rem_list.get_first_child()
            if row is None: break
            rem_list.remove(row)
        proj_order.clear(); rem_sig_store.clear()
        for r in sorted(proj.remotes):
            proj_order.append(r); rem_list.append(Gtk.Label(label=r, xalign=0))
        if proj_order: rem_list.select_row(rem_list.get_row_at_index(0)); show_remote()
    def show_remote(_r=None):
        rem_sig_store.clear(); r = cur_remote_name()
        if not r: return
        for n, s in sorted(proj.remotes.get(r, {}).items()):
            rem_sig_store.append([n, s.proto or "RAW", f"{s.addr:04X}" if s.kind == "decoded" else "—",
                                  f"{s.cmd:04X}" if s.kind == "decoded" else f"{len(s.timings)} Timings"])
    rem_list.connect("row-selected", lambda *a: show_remote())
    def need_remote():
        r = cur_remote_name()
        if not r: show_info("Bitte eine Fernbedienung auswählen.")
        return r
    def do_rename_remote():
        r = need_remote(); nn = new_name.get_text().strip()
        if not r or not nn: show_info("Fernbedienung wählen und neuen Namen eintragen."); return
        if nn in proj.remotes: show_info(f"„{nn}“ existiert bereits."); return
        proj.remotes[nn] = proj.remotes.pop(r); proj.save(); refresh_remotes(); refresh_remotes_page()
        set_status(f"● Umbenannt: {r} → {nn}", True)
    def do_dup_remote():
        r = need_remote()
        if not r: return
        nn = new_name.get_text().strip() or (r + " (Kopie)"); base, i = nn, 2
        while nn in proj.remotes: nn = f"{base} {i}"; i += 1
        proj.remotes[nn] = dict(proj.remotes[r]); proj.save(); refresh_remotes(); refresh_remotes_page()
        set_status(f"● Dupliziert: {r} → {nn}", True)
    def do_del_remote():
        r = need_remote()
        if not r: return
        d = Adw.MessageDialog.new(win, "Wirklich löschen?", f"Fernbedienung „{r}“ mit allen Signalen löschen?")
        d.add_response("cancel", "Abbrechen"); d.add_response("yes", "Löschen")
        d.set_response_appearance("yes", Adw.ResponseAppearance.DESTRUCTIVE)
        def _on_resp(_d, resp, r=r):
            d.destroy()
            if resp == "yes":
                del proj.remotes[r]; proj.save(); refresh_remotes(); refresh_remotes_page(); set_status(f"● Gelöscht: {r}", True)
        d.connect("response", _on_resp); d.present()
    flow_buttons(erow, [("✎ Umbenennen", do_rename_remote, "suggested-action"),
                        ("⧉ Duplizieren", do_dup_remote, "neutral"),
                        ("🗑 Fernbedienung löschen", do_del_remote, "destructive-action")])
    mgmt.append(Gtk.Label(label="Signal bearbeiten (Signal in der Tabelle oben auswählen)", xalign=0, css_classes=["subtitle"]))
    def do_rename_signal():
        r, n = cur_remote_name(), cur_signal_name(); nn = new_name.get_text().strip()
        if not n or not nn: show_info("Signal wählen und neuen Namen oben eintragen."); return
        proj.remotes[r][nn] = proj.remotes[r].pop(n); proj.save(); show_remote(); set_status(f"● Signal umbenannt: {n} → {nn}", True)
    def do_del_signal():
        r, n = cur_remote_name(), cur_signal_name()
        if n: del proj.remotes[r][n]; proj.save(); show_remote(); set_status(f"● Signal gelöscht: {n}", True)
    def do_load_signal():
        r, n = cur_remote_name(), cur_signal_name()
        if not n: return
        s_ = proj.remotes[r][n]
        if s_ not in known: known.append(s_); idx = len(known) - 1
        else: idx = known.index(s_)
        if idx >= store.iter_n_children(None):
            store.append([n, s_.proto or "RAW", f"{s_.addr:04X}" if s_.kind == "decoded" else "—",
                          f"{s_.cmd:04X}" if s_.kind == "decoded" else f"{len(s_.timings)} Timings", r])
        nav_click("learn", nav["learn"])
        tree.get_selection().select_iter(store.get_iter((idx,)))
        remote_combo.set_active_text(r); name_entry.set_text(n)
        set_status(f"● Signal „{n}“ geladen — bearbeiten und erneut übernehmen.", True)
    srow = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8); mgmt.append(srow)
    flow_buttons(srow, [("✎ Signal umbenennen", do_rename_signal, "suggested-action"),
                        ("✎ Bearbeiten (Lernen-Seite)", do_load_signal, "neutral"),
                        ("➤ Signal senden", lambda: do_send_sig(proj.remotes[cur_remote_name()][cur_signal_name()]) if cur_signal_name() else None, "neutral"),
                        ("🗑 Signal löschen", do_del_signal, "destructive-action"),
                        ("⇩ Als .ir exportieren", lambda: do_export(cur_remote_name()), "neutral")])
    tip = Gtk.Label(label="Doppelklick auf ein Signal lädt es direkt in den Editor.", xalign=0, css_classes=["subtitle"])
    mgmt.append(tip)
    rem_tree.connect("row-activated", lambda *_a: do_load_signal())
    p2.append(mgmt); stack.add_named(p2, "remotes")

    # ================= DEVICE =================
    p3 = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
    header(p3, "Gerät & Verbindung", "USB-Verbindung zum Flipper Zero (Momentum). Brücken-App am Gerät starten: Apps → Infrared → IR Learn Bridge (Anzeige: USB verbunden).")
    dev_card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10, css_classes=["card"])
    dev_card.set_margin_start(26); dev_card.set_margin_end(26); dev_card.set_margin_top(6)
    din = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
    for m in ("margin_start", "margin_end", "margin_top", "margin_bottom"): din.set_property(m, 18)
    dev_card.append(din); p3.append(dev_card)
    dev_status_lbl = Gtk.Label(label="—", xalign=0, css_classes=["statustext"], wrap=True); din.append(dev_status_lbl)
    stack.add_named(p3, "device")
    p4 = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
    header(p4, "Hilfe", "So lernst du eine Fernbedienung in wenigen Schritten.")
    help_lbl = Gtk.Label(label=(
        "1.  Flipper per USB anschließen, am Gerät „IR Learn Bridge“ starten (USB: verbunden).\n\n"
        "2.  Auf „Signale lernen“ eine Taste der Fernbedienung drücken — sie erscheint in der Tabelle.\n\n"
        "3.  Name eintragen (z. B. Power, Vol+, HDMI 1), Fernbedienung wählen oder neu eintippen (z. B. TV).\n\n"
        "4.  „Signal übernehmen“ klicken. Für weitere Tasten wiederholen.\n\n"
        "5.  Test: Signal auswählen → „Signal senden (Test)“ — der Flipper sendet die Taste per IR.\n\n"
        "6.  Unter „Fernbedienungen“ kannst du Fernbedienungen umbenennen, duplizieren, löschen\n"
        "     und Signale einzeln bearbeiten, senden oder löschen.\n\n"
        "7.  Export: „Als .ir exportieren“ schreibt eine Standard-Flipper-Datei für die SD-Karte.\n\n"
        "Back-Taste am Flipper beendet die App sauber. Unbekannte Protokolle werden als Roh-Timings\n"
        "übertragen und roh wieder gesendet."), xalign=0, wrap=True)
    help_lbl.set_margin_start(26); help_lbl.set_margin_end(26); p4.append(help_lbl)
    stack.add_named(p4, "help")

    # device page buttons (kept in din)
    drow = Gtk.FlowBox(selection_mode=Gtk.SelectionMode.NONE)
    drow.append(btn("↻  Erneut verbinden", lambda: do_reconnect(), "suggested-action"))
    drow.append(btn("➤  PING an den Flipper senden", lambda: do_ping(), "neutral"))
    din.append(drow)
    din.append(Gtk.Label(label="Nach einem Flipper-Neustart wechselt der Port (ttyACM0 ↔ ttyACM1) — die App sucht automatisch neu. "
                               "Unter Linux muss der Benutzer in der Gruppe „dialout“ sein.", xalign=0,
                         css_classes=["subtitle"], wrap=True))
    def do_ping():
        ser = ser_holder.get("ser")
        if ser:
            try: ser.write_line("PING"); set_status("● PING gesendet — Antwort (PONG) im Protokoll prüfen", True)
            except OSError: set_status("● Nicht verbunden", False)
        else: set_status("● Nicht verbunden — Flipper-App gestartet?", False)
    def do_reconnect():
        if ser_holder.get("ser"):
            set_status("● Bereits verbunden — Verbindung läuft. (PING-Button zum Testen)", True); return
        set_status("● Suche Flipper per USB …", False)
        threading.Thread(target=connect_loop, daemon=True).start()

    # ---- dialogs ----
    def show_info(msg):
        d = Adw.MessageDialog.new(win, "IR Learn Bridge", msg); d.add_response("ok", "OK"); d.present()
    def confirm(msg):
        import threading as _t
        result = {}
        ev = _t.Event()
        d = Adw.MessageDialog.new(win, "Sicher?", msg)
        d.add_response("cancel", "Abbrechen"); d.add_response("yes", "Löschen")
        d.set_response_appearance("yes", Adw.ResponseAppearance.DESTRUCTIVE)
        def on_resp(_d, resp):
            result["v"] = (resp == "yes"); ev.set(); d.destroy()
        d.connect("response", on_resp); d.present(); ev.wait()
        return result.get("v", False)

    def set_status(t, ok=False):
        status_lbl.set_text(t)
        try: dev_status_lbl.set_text(t)
        except Exception: pass
        status_lbl.set_css_classes(["statustext-ok" if ok else "statustext"])

    # ---- connection management ----
    ser_holder = {}; stop_flag = threading.Event()
    def reader(ser):
        buf = ""; last, last_t = None, 0.0
        while not stop_flag.is_set():
            try: chunk = os.read(ser.fd, 512).decode(errors="replace")
            except BlockingIOError: time.sleep(0.05); continue
            except OSError:
                ser_holder.pop("ser", None)
                try: ser.close()
                except Exception: pass
                GLib.idle_add(set_status, "● Verbindung verloren — suche Flipper per USB …", False)
                threading.Thread(target=connect_loop, daemon=True).start(); return
            if not chunk: continue
            buf += chunk
            while "\n" in buf:
                line, buf = buf.split("\n", 1); line = line.strip()
                if not line: continue
                GLib.idle_add(logline, line)
                if line.startswith("LEARNED"):
                    sig = Signal(line)
                    key = (sig.kind, sig.proto, sig.addr, sig.cmd, tuple(sig.timings))
                    if key == last and time.time() - last_t < 0.4: continue
                    last, last_t = key, time.time()
                    def add(sig=sig):
                        known.append(sig)
                        store.append([sig.suggest_name(), sig.proto or "RAW",
                                      f"{sig.addr:04X}" if sig.kind == "decoded" else "—",
                                      f"{sig.cmd:04X}" if sig.kind == "decoded" else f"{len(sig.timings)} Timings", "—"])
                        name_entry.set_text(sig.suggest_name())
                        set_status("● Signal empfangen — Name eintragen und „Signal übernehmen“ klicken.", True)
                    GLib.idle_add(add)
    _connecting = {"v": False}
    def connect_loop():
        if _connecting["v"]: return
        _connecting["v"] = True
        try:
            while not stop_flag.is_set() and "ser" not in ser_holder:
                ports = [port_arg] if port_arg else find_flipper_ports()
                for pth in ports:
                    if stop_flag.is_set(): return
                    ser, err = probe(pth)
                    if ser:
                        ser_holder["ser"] = ser
                        GLib.idle_add(set_status, f"● Verbunden: {os.path.basename(str(pth))} (IR Learn Bridge läuft)", True)
                        reader(ser); return
                    GLib.idle_add(set_status, f"● {os.path.basename(str(pth))}: {err} — suche weiter …", False)
                time.sleep(2)
        finally:
            _connecting["v"] = False
    threading.Thread(target=connect_loop, daemon=True).start()
    refresh_remotes(); refresh_remotes_page(); nav_click("learn", nav["learn"])
    Adw.StyleManager.get_default().set_color_scheme(Adw.ColorScheme.FORCE_LIGHT)
    win.present()
    # run main loop until window closed
    loop = GLib.MainLoop()
    win.connect("close-request", lambda *_a: (stop_flag.set(), loop.quit()))
    try: loop.run()
    except KeyboardInterrupt: pass


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port"); ap.add_argument("--headless", action="store_true")
    a = ap.parse_args()
    (run_headless if a.headless else lambda p: run_gui(p))(a.port or (find_flipper_ports() or [None])[0] if a.headless else a.port)
