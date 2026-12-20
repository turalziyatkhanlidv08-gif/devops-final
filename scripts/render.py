import json
import os
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
versions = json.loads(pathlib.Path(sys.argv[2]).read_text()) if len(sys.argv) > 2 else {}

keys = [
    "BASE_DOMAIN",
    "LB_RANGE",
    "INGRESS_IP",
    "INGRESS_NODE",
    "NFS_SERVER",
    "NFS_PATH",
    "REPO_URL",
    "S3_HOST",
    "VELERO_AWS_PLUGIN",
]
values = {k: os.environ[k] for k in keys if k in os.environ}

rendered = []
for tpl in sorted((root / "platform").rglob("*.tpl")):
    text = tpl.read_text()
    for k, v in values.items():
        text = text.replace(f"@@{k}@@", v)
    leftover = re.findall(r"@@[A-Z_]+@@", text)
    if leftover:
        sys.exit(f"{tpl}: unresolved placeholders {sorted(set(leftover))}")
    out = tpl.with_suffix("")
    out.write_text(text)
    rendered.append(str(out.relative_to(root)))

pattern = re.compile(r'(chart: (\S+)\n(\s+)targetRevision: )"\*"')
pinned = []
for app in sorted((root / "platform" / "apps").glob("*.yaml")):
    text = app.read_text()

    def pin(m):
        chart = m.group(2)
        if chart in versions:
            pinned.append(f"{app.name}: {chart} {versions[chart]}")
            return f'{m.group(1)}"{versions[chart]}"'
        return m.group(0)

    new = pattern.sub(pin, text)
    if new != text:
        app.write_text(new)

print("rendered:")
for r in rendered:
    print(f"  {r}")
print("pinned chart versions:")
for p in pinned:
    print(f"  {p}")
