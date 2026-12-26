// Acme network demo: draws the running lab and lets you act on it.
"use strict";

// ---------- icons (small inline SVGs, one per graph-icon value) ----------
const ICON = {
  cloud:    '<path d="M18 44h30a10 10 0 0 0 0-20 14 14 0 0 0-27-3A11 11 0 0 0 18 44z" fill="#6b7d95"/>',
  firewall: '<rect x="8" y="12" width="48" height="40" rx="4" fill="#e0533d"/><path d="M8 25h48M8 38h48M32 12v13M20 25v13M44 25v13M32 38v14" stroke="#7a1f12" stroke-width="3"/>',
  spine:    '<rect x="6" y="20" width="52" height="24" rx="5" fill="#2b6fd6"/><path d="M16 29h22l-5-5M48 35H26l5 5" stroke="#fff" stroke-width="3" fill="none"/><circle cx="50" cy="28" r="2.5" fill="#9fe3a6"/>',
  switch:   '<rect x="6" y="22" width="52" height="20" rx="4" fill="#3d8bfd"/><path d="M14 30h20l-4-4M50 34H30l4 4" stroke="#fff" stroke-width="3" fill="none"/>',
  server:   '<rect x="16" y="8" width="32" height="48" rx="3" fill="#7c8ea6"/><path d="M20 20h24M20 32h24M20 44h24" stroke="#3b4a5e" stroke-width="3"/><circle cx="42" cy="14" r="2" fill="#9fe3a6"/>',
  client:   '<rect x="10" y="12" width="44" height="30" rx="3" fill="#a9b7c9"/><rect x="14" y="16" width="36" height="22" fill="#24344b"/><path d="M24 50h16M32 42v8" stroke="#a9b7c9" stroke-width="4"/>',
};
const iconUrl = (k) => "data:image/svg+xml;utf8," + encodeURIComponent(
  `<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64">${ICON[k] || ICON.client}</svg>`);

const $ = (id) => document.getElementById(id);
let cy, topo, selected = null;

// ---------- map ----------
async function load() {
  topo = await (await fetch("/api/topology")).json();
  const groups = [...new Set(topo.nodes.map((n) => n.group).filter(Boolean))];
  const els = groups.map((g) => ({ data: { id: "grp:" + g, label: g.replace("-", " ") }, classes: "group" }));
  for (const n of topo.nodes) {
    els.push({
      data: { id: n.id, label: n.id + (n.ips[0] ? "\n" + n.ips[0] : ""), icon: iconUrl(n.icon),
              parent: n.group ? "grp:" + n.group : undefined },
      position: n.pos ? { x: n.pos.x, y: n.pos.y } : undefined,
      classes: n.up ? "" : "down",
    });
  }
  topo.edges.forEach((e, i) => els.push({ data: { id: "e" + i, source: e.source, target: e.target, ports: e.ports } }));

  if (cy) cy.destroy();
  cy = cytoscape({
    container: $("map"), elements: els, wheelSensitivity: 0.2,
    layout: topo.nodes.every((n) => n.pos) ? { name: "preset", padding: 40 } : { name: "cose" },
    style: [
      { selector: "node", style: {
          "background-image": "data(icon)", "background-width": "100%", "background-height": "100%", "background-opacity": 0, "background-clip": "none",
          width: 46, height: 46, label: "data(label)", color: "#dbe5f1", "font-size": 10,
          "text-wrap": "wrap", "text-valign": "bottom", "text-margin-y": 4,
          "text-outline-color": "#0d1420", "text-outline-width": 2 } },
      { selector: "node.group", style: {
          "background-opacity": 0.06, "background-color": "#3d8bfd", "border-color": "#26344a", "border-width": 1,
          shape: "round-rectangle", label: "data(label)", "text-valign": "top", "text-halign": "center",
          color: "#8597ad", "font-size": 12, "font-weight": 600, padding: 18 } },
      { selector: "node.down", style: { opacity: 0.35 } },
      { selector: "node:selected", style: { "overlay-color": "#3d8bfd", "overlay-opacity": 0.25, "overlay-padding": 6 } },
      { selector: "edge", style: { width: 2, "line-color": "#33465f", "curve-style": "bezier" } },
      { selector: "edge.ok", style: { "line-color": "#2fbf71", width: 5 } },
      { selector: "edge.blocked", style: { "line-color": "#ef4f5f", width: 5 } },
      { selector: "edge.noanswer", style: { "line-color": "#f2a541", width: 5 } },
      { selector: "node.fw-block", style: { "overlay-color": "#ef4f5f", "overlay-opacity": 0.45, "overlay-padding": 10 } },
      { selector: "node.fw-pass", style: { "overlay-color": "#2fbf71", "overlay-opacity": 0.35, "overlay-padding": 10 } },
      { selector: "#pkt", style: { width: 14, height: 14, "background-color": "#fff", "background-opacity": 1,
          "border-width": 3, "border-color": "#3d8bfd", label: "" } },
    ],
  });
  cy.on("tap", "node", (ev) => { if (!ev.target.hasClass("group") && ev.target.id() !== "pkt") select(ev.target.id()); });
  cy.on("tap", (ev) => { if (ev.target === cy) select(null); });
  const up = topo.nodes.filter((n) => n.up).length;
  $("summary").textContent = `${up}/${topo.nodes.length} devices running`;
  if (selected) select(selected);
}

// ---------- side panel ----------
function select(id) {
  selected = id;
  $("panel-empty").hidden = !!id;
  $("panel-node").hidden = !id;
  if (!id) return;
  const n = topo.nodes.find((x) => x.id === id);
  $("n-name").textContent = n.id;
  const rows = [["Zone", n.zone || "-"], ["IP", n.ips.join(", ") || "-"], ["Type", n.kind], ["State", n.status]];
  $("n-meta").innerHTML = rows.map(([k, v]) => `<div><span>${k}</span><span>${v}</span></div>`).join("");
  $("send-box").hidden = !n.canSend;
  $("btn-term").textContent = n.kind === "arista_ceos" ? "⌨ Open switch CLI" : n.id === "FIREWALL" ? "⌨ Open firewall console" : "⌨ Open terminal";
  const dsts = topo.nodes.filter((x) => x.id !== id && (x.ips.length || x.id === "FIREWALL") && !["ISP", "PC.REMOTE"].includes(x.id));
  $("dst").innerHTML = dsts.map((x) => `<option value="${x.id}">${x.id}${x.zone ? " · " + x.zone : ""}</option>`).join("")
    + `<option value="INTERNET">Internet (1.1.1.1)</option>`;
  $("svc").innerHTML = Object.entries(topo.services).map(([k, v]) => `<option value="${k}">${v}</option>`).join("");
  $("result").innerHTML = "";
}

// ---------- send traffic + animate the path ----------
function route(a, b) {
  const r = cy.elements().not(".group").aStar({ root: "#" + a, goal: "#" + b });
  return r.found ? r.path : cy.collection();
}

async function animate(path, cls) {
  const nodes = path.nodes();
  if (!nodes.length) return;
  let pkt = cy.getElementById("pkt");
  if (!pkt.length) pkt = cy.add({ data: { id: "pkt" }, position: { ...nodes[0].position() } });
  pkt.style("border-color", cls === "ok" ? "#2fbf71" : cls === "blocked" ? "#ef4f5f" : "#f2a541");
  pkt.position({ ...nodes[0].position() });
  for (let i = 1; i < nodes.length; i++) {
    await pkt.animation({ position: { ...nodes[i].position() }, duration: 380, easing: "ease-in-out-sine" }).play().promise();
    path.edges().filter((e) => e.connectedNodes().contains(nodes[i]) && e.connectedNodes().contains(nodes[i - 1])).addClass(cls);
  }
}

function clearPaths() {
  cy.elements().removeClass("ok blocked noanswer fw-block fw-pass");
  cy.getElementById("pkt").remove();
}

async function send() {
  const src = selected, dst = $("dst").value, svc = $("svc").value;
  $("btn-send").disabled = true;
  $("result").innerHTML = `<div class="verdict noanswer">Sending…<small>${topo.services[svc]} from ${src} to ${dst}</small></div>`;
  clearPaths();
  let r;
  try {
    r = await (await fetch("/api/send", { method: "POST", headers: { "Content-Type": "application/json" },
                                          body: JSON.stringify({ src, dst, service: svc }) })).json();
  } finally { $("btn-send").disabled = false; }
  if (r.error) { $("result").innerHTML = `<div class="verdict blocked">${r.error}</div>`; return; }

  const end = dst === "INTERNET" ? "ISP" : dst;
  const cls = r.ok ? "ok" : r.blocked_by_fw ? "blocked" : "noanswer";
  if (r.same_subnet) {
    await animate(route(src, end), cls);                    // same zone: the firewall never sees it
  } else {
    await animate(route(src, "FIREWALL"), r.blocked_by_fw ? "blocked" : cls);
    cy.getElementById("FIREWALL").addClass(r.blocked_by_fw ? "fw-block" : "fw-pass");
    if (!r.blocked_by_fw && end !== "FIREWALL") await animate(route("FIREWALL", end), cls);
  }

  const title = r.ok ? "Allowed ✔" : r.blocked_by_fw ? "Blocked by the firewall ✖" : "No answer";
  const why = r.ok ? (r.same_subnet ? "same zone: the firewall is not on this path" : "the firewall let it through")
            : r.blocked_by_fw ? "the firewall dropped the packet"
            : r.same_subnet ? "same zone, so not the firewall: service not running?" : "the firewall did not log a block: service not running, or not logged";
  const log = r.firewall.length ? r.firewall.slice(-3).map((h) =>
      `<div><b>${h.time}</b> ${h.action.toUpperCase()} on ${h.interface} · ${h.proto}${h.port ? "/" + h.port : ""}<br><b>rule:</b> ${h.rule}</div>`).join("")
    : "<div><b>no log line for this flow</b> (allow rules are not logged)</div>";
  $("result").innerHTML = `
    <div class="verdict ${cls}">${title}<small>${r.src_zone} ${r.src_ip} → ${r.dst_zone} ${r.dst_ip} · ${why}</small></div>
    <div class="fwlog"><b>Firewall log</b>${log}</div>
    <p><code>$ ${r.cmd}</code></p>`;
}

// ---------- test suite ----------
function runTests() {
  const out = $("t-out"); out.innerHTML = ""; $("tests").hidden = false; $("btn-tests").disabled = true;
  let pass = 0, fail = 0;
  const ws = new WebSocket(`ws://${location.host}/api/tests`);
  ws.onmessage = (ev) => {
    const line = ev.data;
    if (line.startsWith("__EXIT__")) { $("btn-tests").disabled = false; return; }
    const span = document.createElement("span");
    if (line.startsWith("PASS")) { span.className = "pass"; pass++; }
    else if (line.startsWith("FAIL")) { span.className = "fail"; fail++; }
    else if (line.startsWith("--")) span.className = "sec";
    span.textContent = line + "\n";
    out.appendChild(span); out.scrollTop = out.scrollHeight;
    $("t-count").innerHTML = `<span style="color:var(--ok)">${pass} pass</span> · <span style="color:var(--blocked)">${fail} fail</span>`;
  };
  ws.onclose = () => { $("btn-tests").disabled = false; };
}

// ---------- terminal ----------
let term, termWs;
function openTerm() {
  const n = topo.nodes.find((x) => x.id === selected);
  if (termWs) termWs.close();
  $("termwin").hidden = false;
  $("term-title").textContent = n.id;
  $("term").innerHTML = "";
  term = new Terminal({ fontSize: 13, theme: { background: "#0b111b" }, cursorBlink: true });
  const fit = new FitAddon.FitAddon();
  term.loadAddon(fit); term.open($("term")); fit.fit();
  termWs = new WebSocket(`ws://${location.host}/api/term/${encodeURIComponent(n.id)}`);
  termWs.binaryType = "arraybuffer";
  termWs.onopen = () => termWs.send(`\x1b[resize:${term.cols},${term.rows}]`);
  termWs.onmessage = (ev) => term.write(new Uint8Array(ev.data));
  termWs.onclose = () => term.write("\r\n[session closed]\r\n");
  term.onData((d) => termWs.readyState === 1 && termWs.send(d));
  term.focus();
}

// ---------- wiring ----------
$("btn-send").onclick = send;
$("btn-term").onclick = openTerm;
$("btn-tests").onclick = runTests;
$("btn-refresh").onclick = load;
document.querySelectorAll("[data-close]").forEach((b) => b.onclick = () => {
  $(b.dataset.close).hidden = true;
  if (b.dataset.close === "termwin" && termWs) termWs.close();
});
load();
