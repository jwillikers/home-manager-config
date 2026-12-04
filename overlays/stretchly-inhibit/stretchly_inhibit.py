#!/usr/bin/env python3
"""Pause Stretchly breaks during online meetings, while watching videos, and optionally for local multiplayer.

Breaks are paused while a microphone is in use or a video is playing, and resumed once neither is the case.
Games alone don't pause breaks.

Microphone use is detected through recording streams on the PulseAudio server, which is pipewire-pulse in practice.
Games often open recording streams without ever using the microphone.
Wine and Proton open the capture device as part of initializing audio,
and games with voice chat may record continuously even when nobody speaks.
To keep breaks running while playing, recording streams are ignored when:

* The stream is corked, i.e. opened but not actually recording.
* The stream records a monitor source, which captures audio output rather than a microphone.
  Screen recorders, such as Steam's game recording, do this.
* The stream belongs to a game.

Videos are detected through requests to keep the screen on with the org.freedesktop.ScreenSaver D-Bus interface,
which is how browsers and media players prevent the screen from blanking while playing a video.
They don't make these requests when only playing audio.
This monitors the session bus for these requests,
so requests made before this program started are missed.
Games make these requests as well, so they are ignored when they come from a game,
or when their reason mentions a game, like SDL's default reason, "Playing a game".

Games are processes run by Wine, processes launched by Steam or another game launcher, and Steam itself.

Requests from wake daemons are ignored as well.
joystickwake keeps the screen on while a controller is in use to stop it blanking during gamepad-only play,
which would otherwise pause breaks for the whole time a game is being played with a controller.

Requests for screen captures are ignored too.
Chromium keeps the screen on while anything captures a tab, such as an extension taking screenshots of a page,
which happens repeatedly for some extensions without any video playing.
Chromium keeps the screen on for videos with a different reason, so those still pause breaks.

Optionally, breaks are also paused while the user is away, according to an idle monitor command.
The command prints a line with "idle" once the user has been away long enough and "active" when they return.
While nobody is around, breaks would keep opening windows,
which wakes the screen and restarts the desktop's idle timers so the screen never stays off or locks.
When the user returns, breaks are reset instead of resumed, since being away counts as a break.
The idle time should be longer than the longest break, since pausing ends a break that's in progress,
and shorter than the time between breaks, so that the next break doesn't open while the user is away.

Optionally, breaks are also paused while enough gamepads are connected, such as when playing games locally with friends.
Gamepads are input devices with the south face button, i.e. A on an Xbox controller.
Each controller counts once, even when it has separate input devices for its motion sensors or touchpad.
Virtual gamepads are ignored, like the ones which Steam Input creates for every physical controller,
as are the Steam Deck's built-in controls.
"""

import argparse
import json
import logging
import os
import queue
import re
import shlex
import socket
import struct
import subprocess
import sys
import threading
import time
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from typing import TYPE_CHECKING, Any

if TYPE_CHECKING:
    from jeepney.io.blocking import DBusConnection
    from jeepney.low_level import Message

log = logging.getLogger("stretchly-inhibit")

# Objects from the JSON output of pactl, such as streams, sources, and clients
PulseObject = dict[str, Any]

# A thread watching for events puts None in the queue when something changes and an error message when it fails.


@dataclass
class IdleChanged:
    """The idle monitor reported that the user went away or returned."""

    idle: bool


# Events are errors, changes in idleness, or None for anything else that might change whether to pause.
Events = queue.Queue[str | IdleChanged | None]

# Environment variables that game launchers set for the games that they run.
# Steam sets SteamAppId and SteamGameId for native and Proton games, and Proton adds STEAM_COMPAT_APP_ID.
# Wine, Proton, Lutris, Heroic, and Bottles set WINEPREFIX.
GAME_ENVIRONMENT_VARIABLES = (
    "SteamAppId",
    "SteamGameId",
    "STEAM_COMPAT_APP_ID",
    "WINEPREFIX",
)

# Binaries of games, i.e. Windows programs under Wine or Proton, and of Steam itself.
# libpulse names the binary after /proc/self/exe, which is Wine's loader,
# but some versions of Wine report the name of the Windows executable instead.
GAME_BINARY = re.compile(r"^(wine(64)?(-preloader)?|.*\.exe|steam|steamwebhelper|gamescope)$", re.IGNORECASE)

# Reasons for keeping the screen on which indicate a game.
# SDL uses "Playing a game" by default.
GAME_REASON = re.compile(r"\bgam(e|es|ing)\b", re.IGNORECASE)

# Applications which keep the screen on for reasons other than playing a video.
# joystickwake keeps the screen on while a controller is in use, which is exactly when breaks should keep running.
# Only the name reported in the request identifies it, because the process is a Python interpreter
# running a wrapped script, so neither its executable nor its command name mentions joystickwake.
WAKE_DAEMON = re.compile(r"^joystickwake$", re.IGNORECASE)

# The reason Chromium gives for keeping the screen on while capturing a tab, such as for a screenshot.
# Chromium uses "Video Wake Lock" while playing a video.
CAPTURE_REASON = re.compile(r"^Capturing$", re.IGNORECASE)

# Lines from pactl subscribe look like: Event 'new' on source-output #258
EVENT = re.compile(r"^Event '(?P<event>[^']+)' on (?P<facility>[\w-]+) #(?P<index>\d+)$")

# Events which may change whether a microphone is in use.
# A change event on a source-output includes it being corked or uncorked.
# A source can be added or removed after a stream starts recording from it, which affects whether it's a monitor.
RELEVANT_FACILITIES = ("source-output", "source")

# The key code of the south face button, BTN_SOUTH, which every gamepad has.
BTN_SOUTH = 0x130

# The Steam Deck's built-in controls, by USB vendor and product ID
IGNORED_GAMEPADS = {(0x28DE, 0x1205)}

# How often to check which gamepads are connected, in seconds
GAMEPAD_SCAN_INTERVAL = 5

SCREENSAVER = "org.freedesktop.ScreenSaver"
DBUS = "org.freedesktop.DBus"

# Match rules for monitoring requests to keep the screen on.
# The cookie identifying a request is in the reply to the Inhibit call.
# Requests are dropped when the client which made them disconnects from the bus.
SCREENSAVER_MATCH_RULES = [
    f"type='method_call',interface='{SCREENSAVER}',member='Inhibit'",
    f"type='method_call',interface='{SCREENSAVER}',member='UnInhibit'",
    f"type='method_return',sender='{SCREENSAVER}'",
    f"type='signal',sender='{DBUS}',interface='{DBUS}',member='NameOwnerChanged'",
]


def pactl_list(kind: str) -> list[PulseObject]:
    output = subprocess.run(
        ["pactl", "--format=json", "list", kind],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    result: list[PulseObject] = json.loads(output) if output.strip() else []
    return result


def read_environment(pid: int | str, proc: str = "/proc") -> set[str] | None:
    """Return the names of the environment variables of a process, or None if they can't be read."""
    try:
        with open(os.path.join(proc, str(pid), "environ"), "rb") as file:
            environ = file.read()
    except OSError:
        return None
    return {entry.split(b"=", 1)[0].decode(errors="replace") for entry in environ.split(b"\0") if entry}


def read_executable(pid: int | str, proc: str = "/proc") -> str | None:
    """Return the name of the executable of a process, or None if it can't be read."""
    try:
        return os.path.basename(os.readlink(os.path.join(proc, str(pid), "exe")))
    except OSError:
        return None


def process_matches_binary(pid: int | str, binary: str, proc: str = "/proc") -> bool:
    """Return whether a process runs the given binary.

    libpulse names the binary after /proc/self/exe,
    which differs from the command name when the binary is run through a symlink.
    The kernel truncates command names to 15 characters.
    """
    if read_executable(pid, proc) == binary:
        return True
    try:
        with open(os.path.join(proc, str(pid), "comm")) as file:
            return file.read().rstrip("\n") == binary[:15]
    except OSError:
        return False


def is_game_process(pid: int | str, proc: str = "/proc") -> bool:
    executable = read_executable(pid, proc)
    if executable and GAME_BINARY.match(executable):
        return True
    environment = read_environment(pid, proc)
    return bool(environment and environment.intersection(GAME_ENVIRONMENT_VARIABLES))


def stream_pid(stream: PulseObject, proc: str = "/proc") -> int | None:
    """Return the process ID of the client which owns a stream, or None if it isn't known.

    PipeWire only knows the process ID of pipewire-pulse itself for PulseAudio clients,
    so this relies on the process ID which the client reports.
    Inside a Flatpak sandbox, the reported process ID is from the sandbox's PID namespace,
    where it may belong to an unrelated process on the host.
    To avoid this, the process must match the stream's binary.
    """
    properties = stream.get("properties", {})
    pid = str(properties.get("application.process.id", ""))
    binary = properties.get("application.process.binary", "")
    if not pid.isdigit() or not binary:
        return None
    if not process_matches_binary(pid, binary, proc):
        log.debug("Process %s doesn't match the binary %s of stream %s", pid, binary, describe_stream(stream))
        return None
    return int(pid)


def is_game_stream(stream: PulseObject, proc: str = "/proc") -> bool:
    binary = str(stream.get("properties", {}).get("application.process.binary", ""))
    if GAME_BINARY.match(binary):
        return True
    pid = stream_pid(stream, proc)
    return pid is not None and is_game_process(pid, proc)


def is_monitor(source: PulseObject | None) -> bool:
    if source is None:
        return False
    return source.get("properties", {}).get("device.class") == "monitor" or str(source.get("name", "")).endswith(
        ".monitor"
    )


def describe_stream(stream: PulseObject) -> str:
    properties = stream.get("properties", {})
    name = properties.get("application.name") or properties.get("application.process.binary") or "unknown"
    return f"#{stream.get('index')} ({name})"


def microphone_streams(
    streams: list[PulseObject], sources: list[PulseObject], proc: str = "/proc"
) -> list[PulseObject]:
    """Return the recording streams which are actively using a microphone."""
    sources_by_index = {source.get("index"): source for source in sources}
    active: list[PulseObject] = []
    for stream in streams:
        if stream.get("corked"):
            log.debug("Ignoring corked stream %s", describe_stream(stream))
        elif is_monitor(sources_by_index.get(stream.get("source"))):
            log.debug("Ignoring stream %s recording a monitor source", describe_stream(stream))
        elif is_game_stream(stream, proc):
            log.debug("Ignoring stream %s from a game", describe_stream(stream))
        else:
            active.append(stream)
    return active


@dataclass(frozen=True)
class Gamepad:
    name: str
    # The path of the controller in sysfs, which is shared by all of its input devices
    controller: str


def has_key(capabilities: str, code: int) -> bool:
    """Return whether a key code is set in a capabilities bitmap from sysfs.

    The bitmap is a list of hexadecimal words the size of the kernel's long, most significant word first.
    """
    bits = struct.calcsize("l") * 8
    value = 0
    for word in capabilities.split():
        value = (value << bits) | int(word, 16)
    return bool(value >> code & 1)


def read_sysfs(path: str) -> str | None:
    try:
        with open(path) as file:
            return file.read().strip()
    except OSError:
        return None


def gamepads(sysfs: str = "/sys/class/input") -> list[Gamepad]:
    """Return the connected physical gamepads, excluding the Steam Deck's built-in controls."""
    found: dict[str, Gamepad] = {}
    try:
        names = sorted(name for name in os.listdir(sysfs) if name.startswith("input"))
    except OSError:
        return []
    for name in names:
        device = os.path.realpath(os.path.join(sysfs, name))
        # Devices created with uinput, like Steam Input's virtual gamepads.
        # Bluetooth LE devices are also virtual, but they are in /sys/devices/virtual/misc/uhid.
        if "/devices/virtual/input/" in device:
            continue
        capabilities = read_sysfs(os.path.join(device, "capabilities", "key"))
        vendor = read_sysfs(os.path.join(device, "id", "vendor"))
        product = read_sysfs(os.path.join(device, "id", "product"))
        try:
            if capabilities is None or not has_key(capabilities, BTN_SOUTH):
                continue
            if vendor is not None and product is not None and (int(vendor, 16), int(product, 16)) in IGNORED_GAMEPADS:
                continue
        except ValueError:
            continue
        # Input devices are in an input directory under the controller.
        controller = os.path.dirname(os.path.dirname(device))
        found.setdefault(controller, Gamepad(read_sysfs(os.path.join(device, "name")) or name, controller))
    return list(found.values())


def parse_event(line: str) -> tuple[str, str] | None:
    """Return the event and facility from a line of pactl subscribe output, or None if it doesn't match."""
    match = EVENT.match(line.strip())
    if match is None:
        return None
    return match.group("event"), match.group("facility")


@dataclass(frozen=True)
class ScreenInhibition:
    """A request to keep the screen on."""

    sender: str
    application: str
    reason: str
    pid: int | None
    # Why this request doesn't indicate a video, such as "a game", or None when it does
    ignored: str | None

    def __str__(self) -> str:
        return f"{self.application or 'unknown'} ({self.reason or 'no reason given'})"


class ScreenInhibitions:
    """Track requests to keep the screen on from the messages to and from the org.freedesktop.ScreenSaver service."""

    def __init__(self, proc: str = "/proc") -> None:
        self.proc = proc
        self.lock = threading.Lock()
        # Inhibit calls awaiting their reply, keyed by the sender and serial number of the call
        self.pending: dict[tuple[str, int], ScreenInhibition] = {}
        # Active requests, keyed by cookie
        self.active: dict[int, ScreenInhibition] = {}

    def ignored_reason(self, application: str, reason: str, pid: int | None) -> str | None:
        """Return why a request to keep the screen on doesn't indicate a video, or None when it does."""
        if WAKE_DAEMON.match(application):
            return "a wake daemon"
        if CAPTURE_REASON.match(reason):
            return "a screen capture"
        if GAME_REASON.search(reason) or GAME_BINARY.match(application):
            return "a game"
        if pid is not None and is_game_process(pid, self.proc):
            return "a game"
        return None

    def inhibit_called(self, sender: str, serial: int, application: str, reason: str, pid: int | None) -> None:
        ignored = self.ignored_reason(application, reason, pid)
        inhibition = ScreenInhibition(sender, application, reason, pid, ignored)
        log.debug("%s requested to keep the screen on from process %s", inhibition, pid)
        with self.lock:
            self.pending[(sender, serial)] = inhibition

    def reply_received(self, destination: str, reply_serial: int, body: Sequence[Any]) -> bool:
        """Return whether the reply activated a request."""
        with self.lock:
            inhibition = self.pending.pop((destination, reply_serial), None)
            if inhibition is None or len(body) != 1:
                return False
            self.active[body[0]] = inhibition
        if inhibition.ignored:
            log.info(
                "Ignoring the request from %s to keep the screen on, since it's from %s",
                inhibition,
                inhibition.ignored,
            )
        else:
            log.info("%s is keeping the screen on", inhibition)
        return True

    def uninhibit_called(self, cookie: int) -> bool:
        """Return whether a request was removed."""
        with self.lock:
            inhibition = self.active.pop(cookie, None)
        if inhibition is None:
            return False
        log.info("%s stopped keeping the screen on", inhibition)
        return True

    def name_lost(self, name: str) -> bool:
        """Drop requests when the client that made them disconnects or the service is replaced.

        Return whether any requests were removed.
        """
        with self.lock:
            if name == SCREENSAVER:
                removed = list(self.active.values())
                self.active.clear()
                self.pending.clear()
            else:
                removed = [inhibition for inhibition in self.active.values() if inhibition.sender == name]
                self.active = {cookie: i for cookie, i in self.active.items() if i.sender != name}
                self.pending = {key: i for key, i in self.pending.items() if i.sender != name}
        for inhibition in removed:
            log.info("%s stopped keeping the screen on by disconnecting", inhibition)
        return bool(removed)

    def videos(self) -> list[ScreenInhibition]:
        """Return the active requests to keep the screen on which indicate a video."""
        with self.lock:
            return [inhibition for inhibition in self.active.values() if not inhibition.ignored]


class ScreenSaverMonitor:
    """Feed messages from a D-Bus monitor connection to ScreenInhibitions."""

    def __init__(self, inhibitions: ScreenInhibitions, process_id: Callable[[str], int | None]) -> None:
        self.inhibitions = inhibitions
        # Return the process ID of a bus connection, or None if it's unknown
        self.process_id = process_id

    def handle(self, message: "Message") -> bool:
        """Return whether the message may have changed which requests are active."""
        # Import here so that the rest of the module doesn't require jeepney.
        from jeepney.low_level import HeaderFields, MessageType

        header = message.header
        fields = header.fields
        member = fields.get(HeaderFields.member)
        if header.message_type == MessageType.method_call and fields.get(HeaderFields.interface) == SCREENSAVER:
            sender = fields.get(HeaderFields.sender)
            if member == "Inhibit" and isinstance(sender, str) and len(message.body) == 2:
                application, reason = message.body
                self.inhibitions.inhibit_called(
                    sender, header.serial, str(application), str(reason), self.process_id(sender)
                )
            elif member == "UnInhibit" and len(message.body) == 1:
                return self.inhibitions.uninhibit_called(message.body[0])
        elif header.message_type == MessageType.method_return:
            destination = fields.get(HeaderFields.destination)
            reply_serial = fields.get(HeaderFields.reply_serial)
            if isinstance(destination, str) and isinstance(reply_serial, int):
                return self.inhibitions.reply_received(destination, reply_serial, message.body)
        elif header.message_type == MessageType.signal and member == "NameOwnerChanged" and len(message.body) == 3:
            name, old_owner, _new_owner = message.body
            if old_owner:
                return self.inhibitions.name_lost(str(name))
        return False


def join(items: Sequence[str]) -> str:
    """Join items into an English list, like "a, b, and c"."""
    if len(items) <= 2:
        return " and ".join(items)
    return ", ".join(items[:-1]) + ", and " + items[-1]


def notify(message: str) -> None:
    """Send a message to systemd when running as a notify service."""
    address = os.environ.get("NOTIFY_SOCKET")
    if not address:
        return
    if address.startswith("@"):
        address = "\0" + address[1:]
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as sock:
        sock.connect(address)
        sock.sendall(message.encode())


class Inhibitor:
    def __init__(
        self,
        dry_run: bool = False,
        proc: str = "/proc",
        list_: Callable[[str], list[PulseObject]] = pactl_list,
        run: Callable[..., object] = subprocess.run,
        inhibitions: ScreenInhibitions | None = None,
        gamepad_threshold: int = 0,
        list_gamepads: Callable[[], list[Gamepad]] = gamepads,
        idle_monitor: Sequence[str] = (),
    ) -> None:
        self.dry_run = dry_run
        self.proc = proc
        self.list = list_
        self.run_command = run
        self.inhibitions = inhibitions if inhibitions is not None else ScreenInhibitions(proc)
        # Pause breaks while at least this many gamepads are connected, or never when zero
        self.gamepad_threshold = gamepad_threshold
        self.list_gamepads = list_gamepads
        # Command reporting when the user goes away and returns, or nothing to never pause for that
        self.idle_monitor = idle_monitor
        self.idle = False
        # Whether the user has been away since breaks were last resumed
        self.rested = False
        self.paused: bool | None = None

    def set_idle(self, idle: bool) -> None:
        self.idle = idle
        if idle:
            self.rested = True

    def stretchly(self, action: str) -> None:
        if self.dry_run:
            log.info("Dry run: would run stretchly %s", action)
            return
        self.run_command(["stretchly", action], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)

    def update(self) -> None:
        """Pause or resume Stretchly when meetings, videos, local multiplayer, or being away start or stop."""
        streams = microphone_streams(self.list("source-outputs"), self.list("sources"), self.proc)
        videos = self.inhibitions.videos()
        connected = self.list_gamepads() if self.gamepad_threshold > 0 else []
        multiplayer = self.gamepad_threshold > 0 and len(connected) >= self.gamepad_threshold
        pause = bool(streams or videos or multiplayer or self.idle)
        if pause == self.paused:
            return
        if pause:
            causes: list[str] = []
            if streams:
                causes.append("a microphone is in use by " + ", ".join(map(describe_stream, streams)))
            if videos:
                causes.append("a video is playing in " + ", ".join(map(str, videos)))
            if multiplayer:
                causes.append(
                    f"{len(connected)} gamepads are connected: " + ", ".join(gamepad.name for gamepad in connected)
                )
            if self.idle:
                causes.append("nobody is using the computer")
            log.info("Pausing Stretchly breaks since %s.", " and ".join(causes))
            self.stretchly("pause")
        else:
            reasons = ["no microphones are in use", "no videos are playing"]
            if self.gamepad_threshold > 0:
                reasons.append(f"fewer than {self.gamepad_threshold} gamepads are connected")
            if self.idle_monitor:
                reasons.append("someone is using the computer")
            listed = join(reasons)
            if self.rested:
                # Resetting breaks also resumes them.
                log.info("Resetting Stretchly breaks after being away since %s.", listed)
                self.stretchly("reset")
                self.rested = False
            else:
                log.info("Resuming Stretchly breaks since %s.", listed)
                self.stretchly("resume")
        self.paused = pause

    def watch_pulseaudio(self, events: Events) -> None:
        with subprocess.Popen(["pactl", "subscribe"], stdout=subprocess.PIPE, text=True, bufsize=1) as subscription:
            assert subscription.stdout is not None
            for line in subscription.stdout:
                parsed = parse_event(line)
                if parsed is not None and parsed[1] in RELEVANT_FACILITIES:
                    events.put(None)
        events.put(f"pactl subscribe exited with status {subscription.returncode}")

    def open_screensaver_monitor(self) -> tuple["DBusConnection", ScreenSaverMonitor]:
        from jeepney.bus_messages import Monitoring, message_bus
        from jeepney.io.blocking import open_dbus_connection

        # Monitor connections can't send messages, so a separate connection looks up process IDs.
        bus = open_dbus_connection(bus="SESSION")
        monitor = open_dbus_connection(bus="SESSION")
        monitor.send_and_get_reply(Monitoring().BecomeMonitor(SCREENSAVER_MATCH_RULES))

        def process_id(sender: str) -> int | None:
            try:
                return int(bus.send_and_get_reply(message_bus.GetConnectionUnixProcessID(sender), timeout=1).body[0])
            # The lookup is best-effort, so any failure only means the process can't be identified.
            except Exception as error:  # noqa: BLE001
                log.debug("Failed to get the process ID of %s: %s", sender, error)
                return None

        return monitor, ScreenSaverMonitor(self.inhibitions, process_id)

    def watch_screensaver(self, events: Events, connection: "DBusConnection", monitor: ScreenSaverMonitor) -> None:
        try:
            while True:
                if monitor.handle(connection.receive()):
                    events.put(None)
        # Report any failure, since an exception would otherwise end this thread silently.
        except Exception as error:  # noqa: BLE001
            events.put(f"Monitoring the session bus failed: {error!r}")

    def watch_gamepads(self, events: Events) -> None:
        """Check for gamepads being connected or disconnected."""
        previous = {gamepad.controller for gamepad in self.list_gamepads()}
        while True:
            time.sleep(GAMEPAD_SCAN_INTERVAL)
            current = {gamepad.controller for gamepad in self.list_gamepads()}
            if current != previous:
                previous = current
                events.put(None)

    def watch_idle(self, events: Events) -> None:
        """Follow the idle monitor's reports of the user going away and returning."""
        with subprocess.Popen(self.idle_monitor, stdout=subprocess.PIPE, text=True, bufsize=1) as monitor:
            assert monitor.stdout is not None
            for line in monitor.stdout:
                state = line.strip()
                if state in ("idle", "active"):
                    events.put(IdleChanged(state == "idle"))
                else:
                    log.warning("Ignoring unexpected output from the idle monitor: %s", state)
        events.put(f"The idle monitor exited with status {monitor.returncode}")

    def run(self) -> int:
        events: Events = queue.Queue()
        connection, monitor = self.open_screensaver_monitor()
        threading.Thread(target=self.watch_screensaver, args=(events, connection, monitor), daemon=True).start()
        threading.Thread(target=self.watch_pulseaudio, args=(events,), daemon=True).start()
        monitored = ["microphone use", "video playback"]
        if self.gamepad_threshold > 0:
            threading.Thread(target=self.watch_gamepads, args=(events,), daemon=True).start()
            monitored.append("gamepads")
        if self.idle_monitor:
            threading.Thread(target=self.watch_idle, args=(events,), daemon=True).start()
            monitored.append("idleness")
        self.update()
        notify(f"READY=1\nSTATUS=Monitoring {join(monitored)}")
        while True:
            event = events.get()
            if isinstance(event, str):
                log.error(event)
                return 1
            if isinstance(event, IdleChanged):
                self.set_idle(event.idle)
            self.update()


def parse_args(argv: Sequence[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0] if __doc__ else None)
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Log when breaks would be paused or resumed instead of running Stretchly",
    )
    parser.add_argument(
        "--pause-for-gamepads",
        type=int,
        default=0,
        metavar="COUNT",
        help="Pause breaks while at least this many gamepads are connected, or never when 0 (default: %(default)s)",
    )
    parser.add_argument(
        "--idle-monitor",
        type=shlex.split,
        default=[],
        metavar="COMMAND",
        help='Pause breaks while this command reports "idle", and reset them once it reports "active"',
    )
    return parser.parse_args(argv)


def main() -> None:
    args = parse_args()
    logging.basicConfig(
        level=os.environ.get("LOG_LEVEL", "INFO"),
        format="%(levelname)s: %(message)s",
    )
    sys.exit(Inhibitor(args.dry_run, gamepad_threshold=args.pause_for_gamepads, idle_monitor=args.idle_monitor).run())


if __name__ == "__main__":
    main()
