"""Read how a connected phone behaves (navigation, launcher, recents, gesture settings) over adb
and write device_profiles/scan_<model>.json. Run: python tools/scan_phone.py [adb serial]"""
import json, os, re, subprocess, sys, tempfile, time

adb = os.path.join(os.environ.get("LOCALAPPDATA", ""), "Android/Sdk/platform-tools/adb.exe")
if not os.path.exists(adb): adb = "adb"
dev = ["-s", sys.argv[1]] if len(sys.argv) > 1 else []

def sh(*a):
    return subprocess.run([adb, *dev, "shell", *a], capture_output=True, text=True, encoding="utf-8", errors="replace").stdout.replace("\r", "").strip()

def settings(ns):
    out = {}
    for line in sh("settings", "list", ns).splitlines():
        if "=" in line:
            k, v = line.split("=", 1); out[k] = v
    return out

props = {k: sh("getprop", k) for k in ["ro.product.manufacturer", "ro.product.brand", "ro.product.model", "ro.build.version.release", "ro.build.version.sdk",
         "ro.miui.ui.version.name", "ro.mi.os.version.name", "ro.vivo.os.version", "ro.build.version.oplusrom", "ro.build.version.realmeui"]}
keep = re.compile(r"gesture|navigation|nav_|swipe|recent|launcher|drawer|island|side_dock|upslide|one_hand|edge|split|multi_?window|notification_and|quick|control_center|screenshot|haptic|auto_rotate|accelerometer", re.I)
cats = {ns: {k: v for k, v in settings(ns).items() if keep.search(k)} for ns in ("system", "secure", "global")}
home = sh("cmd", "package", "resolve-activity", "-a", "android.intent.action.MAIN", "-c", "android.intent.category.HOME")
overlays = [l for l in sh("cmd", "overlay", "list").splitlines() if "[x]" in l and re.search("navbar|gesture", l, re.I)]

# recents screen: what it contains and where the buttons are
sh("input", "keyevent", "3"); time.sleep(1); sh("input", "keyevent", "187"); time.sleep(2)
sh("uiautomator", "dump", "/sdcard/_scan.xml")
tmp = os.path.join(tempfile.gettempdir(), "_scan.xml")
subprocess.run([adb, *dev, "pull", "/sdcard/_scan.xml", tmp], capture_output=True)
nodes = []
if os.path.exists(tmp):
    for n in re.findall(r"<node [^>]*>", open(tmp, encoding="utf-8").read()):
        g = lambda k: (re.search(k + '="([^"]*)"', n) or [0, ""])[1]
        if g("resource-id") or g("text") or g("content-desc"):
            nodes.append({"id": g("resource-id").split("/")[-1], "text": g("text"), "desc": g("content-desc"), "bounds": g("bounds"), "scroll": g("scrollable")})
sh("input", "keyevent", "3")
size = sh("wm", "size"); density = sh("wm", "density")
profile = {"props": props, "screen": size + " " + density, "home": home, "nav_overlays": overlays, "settings": cats, "recents_nodes": nodes}
name = re.sub(r"\W+", "_", props["ro.product.model"] or "phone")
path = os.path.join(os.path.dirname(__file__), "..", "device_profiles", f"scan_{name}.json")
open(path, "w", encoding="utf-8").write(json.dumps(profile, indent=1, ensure_ascii=False))
print("wrote", os.path.abspath(path), "-", sum(len(v) for v in cats.values()), "settings,", len(nodes), "recents nodes")
