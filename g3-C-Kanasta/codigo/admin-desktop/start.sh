#!/bin/sh
# Runs Kanasta Admin inside the container and shows it in the browser (noVNC)
# Clean a stale lock left by a previous run of the same container.
rm -f /tmp/.X0-lock /tmp/.X11-unix/X0
Xvfb :0 -screen 0 1280x800x24 -ac +extension GLX +render -noreset >/tmp/xvfb.log 2>&1 &
i=0
while [ ! -S /tmp/.X11-unix/X0 ] && [ $i -lt 20 ]; do
  sleep 0.5
  i=$((i + 1))
done
export DISPLAY=:0
x11vnc -display :0 -forever -shared -nopw -quiet -rfbport 5900 >/tmp/x11vnc.log 2>&1 &
sleep 1
websockify --web /usr/share/novnc 6080 localhost:5900 >/tmp/websockify.log 2>&1 &
sleep 1
while true; do
  python3 main.py
  sleep 1
done