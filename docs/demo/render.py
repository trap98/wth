#!/usr/bin/env python3
"""Renders the output captured by record.sh as an animated SVG (SMIL, no JavaScript).

GitHub displays an animated SVG in a README; it stays sharp at any size and weighs far
less than a GIF. No dependency beyond the standard library.

usage: render.py <capture dir> <output.svg>
"""
import html
import pathlib
import re
import sys

COLS, ROWS = 122, 24
CW, LH = 7.8, 18  # character width and line height (px)
PAD, BAR = 16, 30  # inner padding, title bar
W = int(COLS * CW + 2 * PAD)
H = int(ROWS * LH + BAR + 8)

FG, BG = "#c9d1d9", "#0d1117"
COLORS = {"31": "#ff7b72", "32": "#3fb950", "36": "#39c5cf", "1": None}
PROMPT = "#d2a8ff"

TYPE_CPS = 22  # command typing speed (characters/s)
LINE = 0.07  # delay per output line (s)
END_PAUSE = 4.0


def segments(line):
    """Line with ANSI codes → [(text, color, bold)]."""
    out, color, bold = [], None, False
    for part in re.split(r"(\x1b\[[0-9;]*m)", line):
        m = re.fullmatch(r"\x1b\[([0-9;]*)m", part)
        if m:
            for code in (m.group(1) or "0").split(";"):
                if code in ("0", ""):
                    color, bold = None, False
                elif code == "1":
                    bold = True
                elif code in COLORS:
                    color = COLORS[code]
        elif part:
            out.append((part, color, bold))
    return out


def tspans(segs):
    s = []
    for text, color, bold in segs:
        attrs = ""
        if color:
            attrs += f' fill="{color}"'
        if bold:
            attrs += ' font-weight="bold"'
        s.append(f"<tspan{attrs}>{html.escape(text)}</tspan>")
    return "".join(s)


def pause_after(plain):
    """Pauses matching what really takes time (cloning) and on summaries."""
    if plain.startswith("▸ ") and "shop_dev" in plain and "→" in plain:
        return 2.0
    if plain.startswith("✓ worktree ready") or plain.startswith("WORKTREE"):
        return 0.6
    if plain.lstrip().startswith("docker compose up -d") or plain.startswith('✓ worktree "'):
        return 2.5
    return 0.0


def main(cap, dest):
    cap = pathlib.Path(cap)
    # Events: (time, content, typing duration or None)
    lines, t = [], 0.6
    for cmd_file in sorted(cap.glob("*.cmd")):
        cmd = "wth " + cmd_file.read_text().strip()
        typing = len(cmd) / TYPE_CPS
        lines.append((t, ("$ ", cmd), typing))
        t += typing + 0.5
        out = cmd_file.with_suffix(".out").read_text().rstrip("\n").split("\n")
        for raw in out:
            lines.append((t, segments(raw), None))
            plain = re.sub(r"\x1b\[[0-9;]*m", "", raw)
            t += LINE + pause_after(plain)
        lines.append((t, [], None))  # blank line between two commands
        t += 0.3
    total = t + END_PAUSE
    title = " · ".join("wth " + f.read_text().strip() for f in sorted(cap.glob("*.cmd")))

    body, scroll = [], []
    for i, (start, content, typing) in enumerate(lines):
        y = (i + 1) * LH
        begin = f"loop.begin+{start:.2f}s"
        hide = '<set attributeName="visibility" to="hidden" begin="loop.begin"/>'
        show = f'<set attributeName="visibility" to="visible" begin="{begin}"/>'
        if typing is not None:
            prompt, cmd = content
            # Typing: a clip rectangle that widens over the command.
            cid = f"c{i}"
            x0 = PAD + 2 * CW
            body.append(
                f'<clipPath id="{cid}"><rect x="{x0}" y="{y - LH + 4}" height="{LH}" width="0">'
                f'<set attributeName="width" to="0" begin="loop.begin"/>'
                f'<animate attributeName="width" from="0" to="{len(cmd) * CW + 2}" '
                f'begin="{begin}" dur="{typing:.2f}s" fill="freeze" calcMode="discrete" '
                f'keyTimes="{";".join(f"{k / len(cmd):.4f}" for k in range(len(cmd)))}" '
                f'values="{";".join(f"{(k + 1) * CW + 2:.1f}" for k in range(len(cmd)))}"/>'
                f"</rect></clipPath>"
                f'<text x="{PAD}" y="{y}" visibility="hidden" xml:space="preserve">{hide}{show}'
                f'<tspan fill="{PROMPT}">{prompt}</tspan></text>'
                f'<text x="{x0}" y="{y}" xml:space="preserve" clip-path="url(#{cid})" font-weight="bold">'
                f"{html.escape(cmd)}</text>"
            )
        else:
            body.append(
                f'<text x="{PAD}" y="{y}" visibility="hidden" xml:space="preserve">{hide}{show}{tspans(content)}</text>'
            )
        # Scrolling: once a line goes past the screen, everything moves up one row.
        if i >= ROWS:
            scroll.append((start, -(i + 1 - ROWS) * LH))

    keys = [0.0] + [s / total for s, _ in scroll]
    vals = ["0 0"] + [f"0 {dy}" for _, dy in scroll]
    anim = (
        f'<animateTransform attributeName="transform" type="translate" calcMode="discrete" '
        f'begin="loop.begin" dur="{total:.2f}s" fill="freeze" '
        f'keyTimes="{";".join(f"{k:.5f}" for k in keys)}" values="{";".join(vals)}"/>'
    )

    svg = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}" role="img" aria-label="Demo: wth new, wth ls, wth rm">
<title>{title}</title>
<rect width="{W}" height="{H}" rx="8" fill="{BG}"/>
<circle cx="18" cy="15" r="6" fill="#ff5f57"/><circle cx="38" cy="15" r="6" fill="#febc2e"/><circle cx="58" cy="15" r="6" fill="#28c840"/>
<text x="{W / 2}" y="20" fill="#8b949e" font-family="ui-sans-serif, system-ui, sans-serif" font-size="12" text-anchor="middle">~/code/shop</text>
<!-- Loop clock: everything else starts relative to loop.begin. -->
<rect width="0" height="0"><animate id="loop" attributeName="x" from="0" to="0" dur="{total:.2f}s" begin="0s;loop.end"/></rect>
<svg x="0" y="{BAR}" width="{W}" height="{H - BAR}">
<g transform="translate(0 {PAD - LH - 4})">
<g font-family="ui-monospace, SFMono-Regular, Menlo, Consolas, 'DejaVu Sans Mono', monospace" font-size="13" fill="{FG}" xml:space="preserve" style="white-space:pre">
{anim}
{chr(10).join(body)}
</g></g></svg>
</svg>
"""
    pathlib.Path(dest).write_text(svg)
    print(f"{dest}: {len(lines)} lines, {total:.1f} s, {len(svg) // 1024} KiB")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(*sys.argv[1:])
