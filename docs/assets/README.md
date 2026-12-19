# Visual Assets (`docs/assets/`)

All UI screenshots in this directory are rendered directly from the real `devui/src/htmlmain.c` and `devui/src/html_view.cpp` framebuffer engine using `devui/scripts/build_preview_mac.sh` with sanitized mock telemetry (zero personal SIM/Wi-Fi/proxy data).

## Regenerating Screenshots

```bash
# 1. Place the device font at devui/fonts/ZTEZhengYuan.ttf (pulled from /usr/ui/fonts/ on U60 Pro)
# 2. Build the host framebuffer renderer (macOS / Linux)
bash devui/scripts/build_preview_mac.sh

# 3. Start mock datad and render 320x480 PPM frames
python3 devui/tests/mock_datad.py 29462 &
DEVUI_FONT=devui/fonts/ZTEZhengYuan.ttf \
DEVUI_PREVIEW_WALLPAPER=/tmp/u60-wp \
DEVUI_PREVIEW_RELAY=1 DEVUI_PREVIEW_VPN=residential \
"$HOME/.cache/devui-preview/preview-host" /tmp/u60-shots 0
```
