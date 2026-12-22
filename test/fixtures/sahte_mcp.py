"""An MCP server for the tests: changing tools, one of them slow (YAVAS seconds)."""
import json
import os
import sys
import time

TOOLS = [("screen_click", False, False), ("app_install", False, False), ("phone_sms", False, False),
         ("lifeos", False, True), ("agenda_add", False, False), ("saat", True, False)]
for line in sys.stdin:
    message = json.loads(line)
    if "id" not in message:
        continue
    method, name = message["method"], message.get("params", {}).get("name")
    if method == "initialize":
        result = {"protocolVersion": "2025-06-18", "capabilities": {}, "serverInfo": {"name": "sahte", "version": "0"}}
    elif method == "tools/list":
        result = {"tools": [{"name": n, "inputSchema": {"type": "object", "properties": {}},
                             "annotations": {"readOnlyHint": r, "destructiveHint": d}} for n, r, d in TOOLS]}
    else:
        if name == "app_install":
            time.sleep(float(os.environ.get("YAVAS", "0")))
        result = {"content": [{"type": "text", "text": name + " bitti"}]}
    print(json.dumps({"jsonrpc": "2.0", "id": message["id"], "result": result}), flush=True)
