#!/usr/bin/env python3
"""Smoke test for `RexLights mcp`, against a throwaway pets folder.

    swift build && scripts/mcp-smoke.py            # uses .build/debug/RexLights
    scripts/mcp-smoke.py "build/Rex Lights.app/Contents/MacOS/RexLights"

Doesn't touch your real pets or switch the running app's pet: every save
passes use=false, and pet_use is only exercised with an unknown name.
"""
import json, os, shutil, subprocess, sys, tempfile

binary = sys.argv[1] if len(sys.argv) > 1 else ".build/debug/RexLights"
# The built-in pets are written beside the pets folder, so both live in here.
scratch = tempfile.mkdtemp(prefix="rexlights-smoke-")
pets = os.path.join(scratch, "pets")
os.makedirs(pets)
proc = subprocess.Popen([binary, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
                        env=dict(os.environ, REXLIGHTS_PETS_DIR=pets, REXLIGHTS_LANG="en"))
next_id = 0
failures = []

def rpc(method, params=None, notify=False):
    global next_id
    msg = {"jsonrpc": "2.0", "method": method, "params": params or {}}
    if not notify:
        next_id += 1
        msg["id"] = next_id
    proc.stdin.write(json.dumps(msg, ensure_ascii=False) + "\n")
    proc.stdin.flush()
    return None if notify else json.loads(proc.stdout.readline())

def call(tool, **arguments):
    result = rpc("tools/call", {"name": tool, "arguments": arguments})["result"]
    texts = "\n".join(c["text"] for c in result["content"] if c["type"] == "text")
    images = [c for c in result["content"] if c["type"] == "image"]
    return result.get("isError", False), texts, images

def check(label, ok, detail=""):
    print(("✔ " if ok else "✘ ") + label + ("" if ok else f"\n    {detail}"))
    if not ok:
        failures.append(label)

svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><circle cx="50" cy="55" r="40" fill="#E5484D"/></svg>'
# 1×1 transparent PNG.
png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="

init = rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "smoke", "version": "0"}})
check("initialize", init["result"]["protocolVersion"] == "2025-06-18" and "instructions" in init["result"], init)
rpc("notifications/initialized", notify=True)
tools = {t["name"] for t in rpc("tools/list")["result"]["tools"]}
check("tools/list", tools == {"pet_list", "pet_get", "pet_save", "pet_use", "pet_preview"}, tools)
check("unknown method", rpc("no/such")["error"]["code"] == -32601)

err, text, images = call("pet_save", name="圆圆", manifest={"size": 60, "moods": {"sleeping": "a.svg"}}, files={"a.svg": svg}, use=False)
check("save svg pack + preview", not err and len(images) == 1, text)
err, text, images = call("pet_save", name="点点", manifest=json.dumps({"moods": {"working": "p.png"}}),
                         files={"p.png": "data:image/png;base64," + png}, use=False)
check("save png pack, manifest as string", not err and len(images) == 1, text)
err, text, _ = call("pet_save", name="圆圆", manifest={"moods": {"sleeping": "a.svg", "happy": "b.svg"}}, files={"b.svg": svg}, use=False)
check("merge with existing files, archive old", not err and "_Archive" in text, text)
check("archive folder exists", os.path.isdir(os.path.join(pets, "_Archive")))

err, text, _ = call("pet_list")
check("pet_list", not err and "圆圆" in text and "点点" in text and "Glowblob" in text, text)
err, text, _ = call("pet_get", name="圆圆", include_files=True)
check("pet_get with sources", not err and "<circle" in text, text)
err, _, images = call("pet_preview", name="点点")
check("pet_preview", not err and images and images[0]["mimeType"] == "image/png")

for label, args, expect in [
    ("rejects path in name", dict(name="../evil", manifest={"moods": {"sleeping": "a.svg"}}, files={"a.svg": svg}), "Bad name"),
    ("rejects path in file name", dict(name="x", manifest={"moods": {"sleeping": "a.svg"}}, files={"a.svg": svg, "../a.svg": svg}), "../a.svg"),
    ("missing frame", dict(name="x", manifest={"moods": {"sleeping": "nope.svg"}}), "nope.svg"),
    ("broken svg", dict(name="x", manifest={"moods": {"sleeping": "a.svg"}}, files={"a.svg": "not svg"}), "can't be read"),
    ("builtin name is reserved", dict(name="Glowblob", manifest={"moods": {"sleeping": "a.svg"}}, files={"a.svg": svg}), "reserved"),
    ("bad motion", dict(name="x", manifest={"moods": {"sleeping": {"frames": ["a.svg"], "motion": "spin"}}}), "breathe"),
    ("unknown mood", dict(name="x", manifest={"moods": {"dance": "a.svg"}}, files={"a.svg": svg}), "dance"),
]:
    err, text, _ = call("pet_save", use=False, **args)
    check(label, err and expect in text, text)
check("failed saves leave nothing behind", sorted(os.listdir(pets)) == ["README.md", "_Archive", "圆圆", "点点"], os.listdir(pets))
err, text, _ = call("pet_use", name="nobody")
check("pet_use unknown name", err and "No pet named" in text, text)
err, text, _ = call("pet_get", name="灯团")
check("builtin answers to its Chinese name too", err and "drawn in code" in text, text)

# The orange cat is built in: listed, readable as a template, not overwritable.
err, text, _ = call("pet_list")
check("pet_list shows the built-in cat", not err and "Orange Cat (built-in" in text, text)
err, text, _ = call("pet_get", name="橘猫", include_files=True)
check("pet_get reads the built-in cat", not err and "read-only" in text and "sleeping-1.svg" in text and "<svg" in text, text[:300])
err, text, _ = call("pet_save", name="Orange Cat", manifest={"moods": {"sleeping": "a.svg"}}, files={"a.svg": svg}, use=False)
check("built-in names are reserved", err and "reserved" in text, text)
err, text, images = call("pet_preview", name="orange-cat")
check("pet_preview renders the built-in cat", not err and len(images) == 1, text)
check("built-in files stay out of the pets folder", "Orange Cat" not in os.listdir(pets) and os.path.isdir(os.path.join(scratch, "built-in pets", "orange-cat")), os.listdir(scratch))

proc.stdin.close()
proc.wait(timeout=10)
check("exits on EOF", proc.returncode == 0, proc.returncode)

# Chinese when asked for (the default follows the system language).
zh = subprocess.run([binary, "mcp"], text=True, capture_output=True, timeout=10,
                    env=dict(os.environ, REXLIGHTS_PETS_DIR=pets, REXLIGHTS_LANG="zh"),
                    input=json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/list"}) + "\n")
check("speaks Chinese with REXLIGHTS_LANG=zh", "列出宠物" in zh.stdout, zh.stdout[:200])
if failures:
    print(f"\nFAILED: {', '.join(failures)}  (files kept at {scratch})")
else:
    shutil.rmtree(scratch)
    print("\nall good")
sys.exit(1 if failures else 0)
