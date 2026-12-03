# SpacePilot views for Autodesk Fusion (part of spacepilot-mac, https://github.com/ostryJR/spacepilot-mac).
#
# Fusion's Legacy SpaceMouse mode only takes motion, and Fusion has no commands for standard views that a keystroke
# could trigger. So the driver (spp-daemon) sends one command per datagram to this add-in's Unix socket, and the
# add-in changes the view with Fusion's public API:
#   view front|back|top|bottom|left|right|iso1|iso2|home     roll cw|ccw
# The socket thread hands each command to Fusion's main thread through a custom event.
import math
import os
import socket
import threading
import time
import traceback

import adsk.core

EVENT_ID = 'io.github.ostryjr.spacepilot-mac.command'
SOCKET_PATH = os.path.expanduser('~/Library/Application Support/spp/fusion-addin.sock')
LOG_PATH = os.path.expanduser('~/Library/Logs/spp-fusion-addin.log')

_app = None
_event = None
_handlers = []
_sock = None
_thread = None
_stop = threading.Event()

V = adsk.core.ViewOrientations
ORIENTATIONS = {
    'front': V.FrontViewOrientation, 'back': V.BackViewOrientation,
    'top': V.TopViewOrientation, 'bottom': V.BottomViewOrientation,
    'left': V.LeftViewOrientation, 'right': V.RightViewOrientation,
    'iso1': V.IsoTopRightViewOrientation, 'iso2': V.IsoTopLeftViewOrientation,
}


def log(msg):
    try:
        with open(LOG_PATH, 'a') as f:
            f.write(time.strftime('%Y-%m-%d %H:%M:%S ') + msg + '\n')
    except OSError:
        pass


def animate_to(vp, jump):
    """Smooth move to where `jump` puts the camera. Fusion jumps for preset orientations and Home, but animates a
    camera given by eye/target/up (like the roll). So: let Fusion compute the end camera, read it back, restore the
    start (all before Fusion redraws), then set the end camera as eye/target/up with a smooth transition."""
    start = vp.camera
    jump()
    end = vp.camera
    start.isSmoothTransition = False
    vp.camera = start
    cam = vp.camera
    cam.eye = end.eye
    cam.target = end.target
    cam.upVector = end.upVector
    cam.viewExtents = end.viewExtents
    cam.isSmoothTransition = True
    vp.camera = cam


def perform(command):
    vp = _app.activeViewport
    if vp is None:
        return
    words = command.split()
    if len(words) != 2:
        log('unknown command: ' + command)
        return
    verb, arg = words
    if verb == 'view' and arg == 'home':
        animate_to(vp, lambda: vp.goHome(False))
    elif verb == 'view' and arg in ORIENTATIONS:
        def jump():
            cam = vp.camera
            cam.viewOrientation = ORIENTATIONS[arg]
            cam.isFitView = True
            cam.isSmoothTransition = False
            vp.camera = cam
        animate_to(vp, jump)
    elif verb == 'roll' and arg in ('cw', 'ccw'):
        # turn the camera's up vector a quarter turn around the line of sight: the model appears to roll
        cam = vp.camera
        axis = cam.eye.vectorTo(cam.target)
        axis.normalize()
        m = adsk.core.Matrix3D.create()
        m.setToRotation(-math.pi / 2 if arg == 'cw' else math.pi / 2, axis, cam.target)
        up = cam.upVector
        up.transformBy(m)
        cam.upVector = up
        cam.isSmoothTransition = True
        vp.camera = cam
    else:
        log('unknown command: ' + command)
        return
    vp.refresh()


class CommandHandler(adsk.core.CustomEventHandler):
    def notify(self, args):
        try:
            perform(args.additionalInfo)
        except Exception:
            log(traceback.format_exc())


def listen():
    while not _stop.is_set():
        try:
            data = _sock.recv(256)
        except socket.timeout:
            continue
        except OSError:
            break
        command = data.decode('utf-8', 'replace').strip()
        if command:
            _app.fireCustomEvent(EVENT_ID, command)


def run(context):
    global _app, _event, _sock, _thread
    try:
        _app = adsk.core.Application.get()
        _event = _app.registerCustomEvent(EVENT_ID)
        handler = CommandHandler()
        _event.add(handler)
        _handlers.append(handler)
        os.makedirs(os.path.dirname(SOCKET_PATH), exist_ok=True)
        if os.path.exists(SOCKET_PATH):
            os.unlink(SOCKET_PATH)
        _sock = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
        _sock.bind(SOCKET_PATH)
        _sock.settimeout(0.5)
        _stop.clear()
        _thread = threading.Thread(target=listen, daemon=True)
        _thread.start()
        log('started, listening on ' + SOCKET_PATH)
    except Exception:
        log(traceback.format_exc())


def stop(context):
    _stop.set()
    try:
        if _thread is not None:
            _thread.join(1)
        if _sock is not None:
            _sock.close()
        if os.path.exists(SOCKET_PATH):
            os.unlink(SOCKET_PATH)
        if _event is not None:
            for h in _handlers:
                _event.remove(h)
            _app.unregisterCustomEvent(EVENT_ID)
        _handlers.clear()
        log('stopped')
    except Exception:
        log(traceback.format_exc())
