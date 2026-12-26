"""Acme network demo: a web page that shows the running lab and drives it.

Run:  ./demo/run.sh   then open http://127.0.0.1:8080
Listens on 127.0.0.1 only: the page can open shells in the lab, so it must never be reachable from outside.
"""
import asyncio, json, os, pty, re, subprocess, time
from pathlib import Path

import yaml
from fastapi import FastAPI, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles

HERE = Path(__file__).parent
LAB_DIR = HERE.parent / "client1"
TOPO = LAB_DIR / "contlab.clab.yml"
LAB = yaml.safe_load(TOPO.read_text())["name"]          # "acme" -> containers are clab-acme-<node>
FW = "172.20.20.2"                                       # firewall management IP (fixed in the YAML)
ZONES = {10: "USERS", 20: "FINANCE", 30: "HR", 40: "IT", 50: "PRINTER", 60: "IOT", 70: "GUEST",
         99: "MGMT", 100: "DMZ", 110: "VPN", 200: "SERVERS"}
# what "send traffic" can do: name -> (label, how to test it)
SERVICES = {
    "ping":     ("Ping (ICMP)",        "ping -c2 -W2 {ip}"),
    "dns":      ("DNS query",          "nslookup google.com {ip}"),
    "http":     ("Web HTTP (80)",      "nc -z -w3 {ip} 80"),
    "https":    ("Web HTTPS (443)",    "nc -z -w3 {ip} 443"),
    "smb":      ("File share SMB (445)", "nc -z -w3 {ip} 445"),
    "ssh":      ("SSH admin (22)",     "nc -z -w3 {ip} 22"),
    "kerberos": ("Kerberos login (88)", "nc -z -w3 {ip} 88"),
    "ldap":     ("LDAP directory (389)", "nc -z -w3 {ip} 389"),
    "print":    ("Printing (9100)",    "nc -z -w3 {ip} 9100"),
}

app = FastAPI()


# ---------- helpers ----------
def sh(cmd, timeout=15):
    """Run a host command, return (exit code, output)."""
    try:
        p = subprocess.run(cmd, shell=isinstance(cmd, str), capture_output=True, text=True, timeout=timeout)
        return p.returncode, (p.stdout + p.stderr).strip()
    except subprocess.TimeoutExpired:
        return 124, "timeout"


def cname(node):
    return f"clab-{LAB}-{node}"


ASKPASS = HERE / "askpass.sh"   # prints the firewall password (lab default) so ssh needs no keyboard
SSH = ["ssh", "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null", "-o", "LogLevel=ERROR",
       "-o", "ControlMaster=auto", "-o", "ControlPath=/tmp/acme-demo-ssh-%r@%h", "-o", "ControlPersist=120"]
SSH_ENV = {**os.environ, "SSH_ASKPASS": str(ASKPASS), "SSH_ASKPASS_REQUIRE": "force"}


def fw(cmd, timeout=15):
    """Run a command on the firewall over SSH (one shared connection, reused for 2 minutes)."""
    try:
        p = subprocess.run(SSH + [f"root@{FW}", cmd], capture_output=True, text=True, timeout=timeout, env=SSH_ENV)
        return p.stdout
    except subprocess.TimeoutExpired:
        return ""


def zone_of(ip):
    m = re.match(r"10\.0\.(\d+)\.", ip or "")
    if m:
        return ZONES.get(int(m.group(1)), "?")
    return {"203": "WAN", "204": "HOME (internet)"}.get((ip or "").split(".")[0], "")


# ---------- topology ----------
def node_ips(name, node):
    """Data IPs of a node: eth1 (and tun0 when the VPN is up) for Linux nodes, Vlan99 for switches."""
    if node.get("kind") == "arista_ceos":
        cfg = (LAB_DIR / node.get("startup-config", "")).read_text()
        m = re.search(r"interface Vlan99\s+ip address (\S+)/", cfg)
        return [m.group(1)] if m else []
    if node.get("kind") != "linux":
        return []
    _, out = sh(["docker", "exec", cname(name), "ip", "-4", "-o", "addr", "show"], 5)
    return [re.search(r"inet (\S+)/", l).group(1) for l in out.splitlines()
            if re.search(r": (eth1|tun0)\s", l) and "inet " in l]


@app.get("/api/topology")
def topology():
    topo = yaml.safe_load(TOPO.read_text())["topology"]
    ann = {}
    af = TOPO.with_name(TOPO.name + ".annotations.json")
    if af.exists():
        ann = {a["id"]: a for a in json.loads(af.read_text()).get("nodeAnnotations", [])}
    _, ps = sh(["docker", "ps", "-a", "--format", "{{.Names}}\t{{.Status}}"])
    status = dict(l.split("\t", 1) for l in ps.splitlines() if "\t" in l)
    nodes = []
    for name, n in topo["nodes"].items():
        labels = n.get("labels") or {}
        a = ann.get(name, {})
        ips = node_ips(name, n)
        st = status.get(cname(name), "not running")
        nodes.append({
            "id": name, "kind": n.get("kind"),
            "icon": labels.get("graph-icon") or a.get("icon", "client"),
            "group": labels.get("graph-group", ""),
            "pos": a.get("position"),
            "ips": ips, "zone": zone_of(ips[0]) if ips else ("" if name != "FIREWALL" else "all zones"),
            "up": st.startswith("Up"), "status": st,
            "canSend": n.get("kind") == "linux",
        })
    edges = []
    for l in topo["links"]:
        a, b = l["endpoints"]
        edges.append({"source": a.split(":")[0], "target": b.split(":")[0], "ports": f"{a.split(':')[1]} - {b.split(':')[1]}"})
    return {"lab": LAB, "nodes": nodes, "edges": edges,
            "services": {k: v[0] for k, v in SERVICES.items()}}


# ---------- firewall log ----------
_rule_names = {}
_if_names = {}


def load_fw_names():
    """Rule label -> description (from the generated ruleset) and device -> interface name (from config.xml)."""
    global _rule_names, _if_names
    for line in fw("cat /tmp/rules.debug").splitlines():
        m = re.search(r'label "([0-9a-f]+)"\s*(?:#\s*(.*))?$', line)
        if m and m.group(1) not in _rule_names:
            _rule_names[m.group(1)] = (m.group(2) or line.split(" label ")[0]).strip()
    import xml.etree.ElementTree as ET
    try:
        for i in ET.fromstring(fw("cat /conf/config.xml")).find("interfaces"):
            _if_names[i.findtext("if")] = (i.findtext("descr") or i.tag).upper()
    except ET.ParseError:
        pass
    _if_names.update({"vtnet1": "WAN", "ovpns1": "OpenVPN"})


def fw_log_lines():
    out = fw("wc -l < /var/log/filter/latest.log").strip()
    return int(out) if out.isdigit() else 0


def fw_log_since(start, src, dst):
    """Firewall log lines written after line `start` that are about src -> dst."""
    out = fw(f"tail -n +{start + 1} /var/log/filter/latest.log")
    hits = []
    for line in out.splitlines():
        if "] " not in line:
            continue
        f = line.split("] ", 1)[1].split(",")
        # f[7] = direction: the decision is taken where the packet comes IN, so skip the "out" copies
        if len(f) < 20 or f[8] != "4" or f[7] != "in" or f[18] != src or f[19] != dst:
            continue
        hits.append({
            "action": f[6], "interface": _if_names.get(f[4], f[4]), "proto": f[16],
            "port": f[21] if len(f) > 21 and f[16] in ("tcp", "udp") else "",
            "rule": _rule_names.get(f[3], f[3] or "?"), "time": line.split()[1][11:19],
        })
    return hits


# ---------- send traffic ----------
def target_ip(src_ips, dst):
    """IP to use for a destination node. The firewall answers on the gateway of the source's zone."""
    if dst == "INTERNET":
        return "1.1.1.1"
    if dst == "FIREWALL":
        return re.sub(r"\.\d+$", ".1", src_ips[0]) if src_ips else ""
    topo = yaml.safe_load(TOPO.read_text())["topology"]["nodes"]
    ips = node_ips(dst, topo.get(dst, {}))
    return ips[0] if ips else ""


@app.post("/api/send")
async def send(req: dict):
    src, dst, svc = req.get("src"), req.get("dst"), req.get("service")
    if svc not in SERVICES:
        return JSONResponse({"error": "unknown service"}, 400)
    topo = yaml.safe_load(TOPO.read_text())["topology"]["nodes"]
    if topo.get(src, {}).get("kind") != "linux":
        return JSONResponse({"error": "this device can't send test traffic"}, 400)
    src_ips = node_ips(src, topo[src])
    # behind the VPN, traffic to the company leaves from the tunnel address
    sip = next((i for i in src_ips if i.startswith("10.0.110.")), src_ips[0] if src_ips else "")
    ip = target_ip(src_ips, dst)
    if not ip:
        return JSONResponse({"error": f"{dst} has no IP"}, 400)
    cmd = SERVICES[svc][1].format(ip=ip)
    if not _rule_names:
        await asyncio.to_thread(load_fw_names)
    start = await asyncio.to_thread(fw_log_lines)
    t0 = time.time()
    code, out = await asyncio.to_thread(sh, ["docker", "exec", cname(src), "timeout", "8", "sh", "-c", cmd], 12)
    await asyncio.sleep(1.0)                                # let the firewall write its log line
    log = await asyncio.to_thread(fw_log_since, start, sip, ip)
    same_subnet = sip.rsplit(".", 1)[0] == ip.rsplit(".", 1)[0]
    blocked_by_fw = any(h["action"] == "block" for h in log)
    return {"ok": code == 0, "src_ip": sip, "dst_ip": ip, "cmd": cmd, "output": out[-600:],
            "ms": int((time.time() - t0) * 1000), "firewall": log, "blocked_by_fw": blocked_by_fw,
            "same_subnet": same_subnet, "src_zone": zone_of(sip), "dst_zone": zone_of(ip) or "Internet"}


# ---------- run test.sh ----------
@app.websocket("/api/tests")
async def run_tests(ws: WebSocket):
    await ws.accept()
    p = await asyncio.create_subprocess_exec("bash", str(LAB_DIR / "test.sh"), stdout=asyncio.subprocess.PIPE,
                                             stderr=asyncio.subprocess.STDOUT)
    try:
        async for line in p.stdout:
            await ws.send_text(line.decode(errors="replace").rstrip("\n"))
        await p.wait()
        await ws.send_text(f"__EXIT__{p.returncode}")
    except WebSocketDisconnect:
        p.kill()


# ---------- terminal in the browser ----------
def shell_cmd(node):
    topo = yaml.safe_load(TOPO.read_text())["topology"]["nodes"]
    kind = topo.get(node, {}).get("kind")
    if kind == "arista_ceos":
        return ["docker", "exec", "-it", cname(node), "Cli"]           # the switch's own CLI
    if node == "FIREWALL":
        return SSH + ["-t", f"root@{FW}"]                          # OPNsense menu over SSH
    if kind == "linux":
        return ["docker", "exec", "-it", cname(node), "sh"]
    return None


@app.websocket("/api/term/{node}")
async def term(ws: WebSocket, node: str):
    await ws.accept()
    cmd = shell_cmd(node)
    if not cmd:
        await ws.close()
        return
    pid, fd = pty.fork()                       # a pseudo-terminal, like the one your terminal app gives a shell
    if pid == 0:
        os.environ.update(SSH_ENV, TERM="xterm-256color")
        os.execvp(cmd[0], cmd)
    loop = asyncio.get_running_loop()
    q = asyncio.Queue()

    def on_output():                           # the shell printed something (empty = it exited)
        try:
            data = os.read(fd, 4096)
        except OSError:
            data = b""
        if not data:
            loop.remove_reader(fd)
        q.put_nowait(data)

    loop.add_reader(fd, on_output)

    async def to_browser():
        while True:
            data = await q.get()
            if not data:
                break
            await ws.send_bytes(data)
        await ws.close()

    task = asyncio.create_task(to_browser())
    try:
        while True:
            msg = await ws.receive_text()
            if msg.startswith("\x1b[resize:"):         # our own message: new terminal size "cols,rows"
                import fcntl, struct, termios
                cols, rows = map(int, msg[9:-1].split(","))
                fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
            else:
                os.write(fd, msg.encode())
    except (WebSocketDisconnect, OSError):
        pass
    finally:
        loop.remove_reader(fd)
        task.cancel()
        try:
            os.kill(pid, 9)
            os.waitpid(pid, 0)
        except OSError:
            pass
        os.close(fd)


# ---------- page ----------
app.mount("/static", StaticFiles(directory=HERE / "static"), name="static")


@app.get("/")
def index():
    return FileResponse(HERE / "static" / "index.html")
