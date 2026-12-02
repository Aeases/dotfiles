// browser-pip: the headless-pip card (shell.qml), showing a browser's
// Picture-in-picture window instead of a headless monitor.
//
//   qs -n -p ~/.local/share/headless-pip/browser-pip.qml
//
// Started by hyprland.lua when a PiP window opens. The window rule
// (window_rules.lua) parks the window on special:pip with render_unfocused, so
// the browser keeps drawing it out of sight (misc:render_unfocused_fps caps
// how often); run by hand, this parks it the same way. Its capture is counted
// out of privacy mode by screenshare.lua. The hidden window is kept the card's
// largest size in real pixels and scaled down, so the picture stays sharp at
// any size and resizing the card never restarts the capture.
//
// Environment:
//   BPIP_TITLE   regex for the PiP window's title (default ^picture-in-picture$, any case)
//   BPIP_FPS     how often the picture updates (default 60)
//   BPIP_SCREEN  which real monitor to show it on (default: the focused one)
//
// Play/pause and skipping go through the browser's MPRIS player. The X closes
// the PiP window (the video pauses, as with the browser's own X); the button
// top right goes back to the tab, still playing. When the window goes, so
// does this.
//
// Drag it about and throw it: it springs into the nearest corner (the one it
// was thrown toward), carrying the speed it was let go with. Drag or flick it
// past the left or right edge and it tucks away, leaving a strip of itself on
// that edge: blurred to a wash of the picture's colours, with a chevron. Drag
// the strip to pull it back out (it follows your finger, and comes into focus
// as it comes on screen), or click it. Drag a corner, or scroll over it, to
// resize. The X closes the PiP window.
//
// Tucked by hand it keeps capturing, slowly (2 a second), for the colours.
// Scripts can tuck it so it captures nothing at all, and bring it back:
//   qs ipc --pid PID call bpip tuck|untuck|tucked

import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Widgets
import Quickshell.Services.Mpris

ShellRoot {
    id: root

    readonly property var titlePattern: new RegExp(Quickshell.env("BPIP_TITLE") || "^picture-in-picture$", "i")
    readonly property int fps: Math.max(1, parseInt(Quickshell.env("BPIP_FPS") || "60"))

    function screenNamed(name) {
        for (const s of Quickshell.screens)
            if (s.name === name)
                return s;
        return null;
    }

    // ── The PiP window ───────────────────────────────────────────────────
    readonly property var pipWindow: {
        for (const t of Hyprland.toplevels.values)
            if (t.wayland && root.titlePattern.test(t.title))
                return t;
        return null;
    }
    readonly property var pipSurface: pipWindow ? pipWindow.wayland : null
    readonly property bool hasWindow: pipSurface !== null
    readonly property string pipSelector: pipWindow ? "address:0x" + String(pipWindow.address).replace(/^0x/, "") : ""

    // Nothing is captured until the window is parked on special:pip, where
    // screenshare.lua counts its capture out of privacy mode. After that it
    // keeps showing even if it is brought out (SUPER+SHIFT+P).
    readonly property bool atPip: !!pipWindow && !!pipWindow.workspace && pipWindow.workspace.name === "special:pip"
    property bool parked: false
    onAtPipChanged: {
        if (atPip)
            parked = true;
    }

    // ── Sharpness ────────────────────────────────────────────────────────
    // The picture is only as sharp as the hidden window, so it is kept the
    // card's LARGEST size in real pixels (the browser draws the video to fit
    // it) and the card scales it down. Resizing the window breaks the capture
    // (a black flash), so it is resized only when the largest size changes,
    // never while the card is. Its size is remembered for the next PiP
    // (persistent_size), so usually it already fits.
    function fitWindow(cardWidth) {
        if (!pipSelector || !seenPicture || cardWidth <= 0)
            return;
        const shownOn = displayScreen ? Hyprland.monitorFor(displayScreen) : null;
        const shownScale = shownOn ? shownOn.scale : 1;
        const windowScale = pipWindow.monitor ? pipWindow.monitor.scale : shownScale;
        const w = Math.round(cardWidth * shownScale / windowScale);
        const h = Math.round(w / stage.aspect);
        if (Math.abs(w - fittedW) < 2)
            return;
        fittedW = w;
        // Already that size (the capture is in real pixels): leave it be.
        if (Math.abs(view.sourceSize.width - w * windowScale) < 2)
            return;
        Quickshell.execDetached(["hyprctl", "eval", `hl.dispatch(hl.dsp.window.resize({ x = ${w}, y = ${h}, window = '${pipSelector}' }))`]);
        // Once the browser has drawn at the new size.
        recaptureAfterFit.restart();
    }
    property real fittedW: 0

    // The video's shape as last captured, kept while a new capture starts.
    property real lastAspect: 16 / 9
    property bool seenPicture: false
    property bool recapturing: false
    function recapture() {
        if (!hasWindow || stage.closing)
            return;
        recapturing = true;
        recaptureSoon.restart();
    }
    Timer {
        id: recaptureAfterFit
        interval: 250
        onTriggered: root.recapture()
    }
    Timer {
        id: recaptureSoon
        interval: 100
        onTriggered: root.recapturing = false
    }

    // Out of sight but still drawn: off its pin, kept rendering, into the
    // special:pip workspace (which nobody looks at). The window rule already
    // does this when the browser opens it; this is for running by hand.
    onPipSelectorChanged: {
        if (!pipSelector)
            return;
        // Only if it isn't parked already: moving a window to the special
        // workspace it is on takes it back out.
        Quickshell.execDetached(["hyprctl", "eval",
            `local w = hl.get_window('${pipSelector}');` +
            `if w and not (w.workspace and w.workspace.name == 'special:pip') then ` +
            `if w.pinned then hl.dispatch(hl.dsp.window.pin({ window = w, action = 'disable' })) end ` +
            `hl.dispatch(hl.dsp.window.set_prop({ window = w, prop = 'render_unfocused', value = '1' })) ` +
            `hl.dispatch(hl.dsp.window.move({ window = w, workspace = 'special:pip', follow = false })) end`]);
    }

    // Gone (closed here, or by the browser): fade out and quit.
    onHasWindowChanged: {
        if (!hasWindow && stage.entered && !returning) {
            stage.closing = true;
            quitSoon.start();
        }
    }
    Timer {
        id: quitSoon
        interval: 250
        onTriggered: Qt.quit()
    }

    // ── Back to the tab ──────────────────────────────────────────────────
    // Closing the PiP window pauses the video, as the browser's own close
    // button does. Its "back to tab" button keeps it playing, so this closes
    // it, waits for that pause, plays it again if it was playing, and brings
    // the browser window showing it forward.
    property bool returning: false
    property bool resumeAfter: false
    property var returnPlayer: null
    function browserWindow() {
        const title = player ? player.trackTitle : "";
        const pid = pipWindow && pipWindow.lastIpcObject ? pipWindow.lastIpcObject.pid : 0;
        let samePid = null;
        for (const t of Hyprland.toplevels.values) {
            if (t === pipWindow)
                continue;
            if (title && t.title.includes(title))
                return t;
            if (pid && t.lastIpcObject && t.lastIpcObject.pid === pid)
                samePid = samePid || t;
        }
        return samePid;
    }
    function backToTab() {
        const tab = browserWindow();
        returning = true;
        returnPlayer = player;
        resumeAfter = !!player && player.isPlaying;
        stage.closing = true;
        if (pipSurface)
            pipSurface.close();
        if (tab)
            Quickshell.execDetached(["hyprctl", "eval", `hl.dispatch(hl.dsp.focus({ window = 'address:0x${String(tab.address).replace(/^0x/, "")}' }))`]);
        if (!resumeAfter)
            quitSoon.start();
        else
            giveUp.start();
    }
    Connections {
        target: root.resumeAfter ? root.returnPlayer : null
        function onIsPlayingChanged() {
            if (!root.returnPlayer.isPlaying) {
                root.resumeAfter = false;
                root.returnPlayer.play();
                quitSoon.restart();
            }
        }
    }
    // The pause never came (or came first): play anyway, and go.
    Timer {
        id: giveUp
        interval: 1500
        onTriggered: {
            if (root.resumeAfter && root.returnPlayer && !root.returnPlayer.isPlaying)
                root.returnPlayer.play();
            quitSoon.restart();
        }
    }

    // The browser's media player: the one in the PiP window's process if it
    // can be told, else any Chromium one, preferring one that is playing.
    readonly property var player: {
        const pid = pipWindow && pipWindow.lastIpcObject ? pipWindow.lastIpcObject.pid : 0;
        let best = null;
        for (const p of Mpris.players.values) {
            const name = p.dbusName || "";
            if (pid && name.endsWith(".instance" + pid))
                return p;
            if (/chromium|chrome|helium/i.test(name) && (!best || (p.isPlaying && !best.isPlaying)))
                best = p;
        }
        return best;
    }
    Component.onCompleted: {
        Hyprland.refreshToplevels();
        if (atPip)
            parked = true;
        displayName = Quickshell.env("BPIP_SCREEN") || (Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : "");
    }

    // Chosen once at start, so the PiP stays put when focus moves between
    // monitors; falls back to any monitor if that one goes away.
    property string displayName: ""
    readonly property var displayScreen: screenNamed(displayName) || Quickshell.screens[0] || null

    // How the last one was left, so the next starts the same: its size (and
    // the size a double-click goes back to), its corner, and whether it was
    // tucked away, on which edge and how high.
    FileView {
        id: savedFile
        path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/browser-pip.json"
        blockLoading: true
        JsonAdapter {
            id: saved
            property real width: -1
            property real restoreWidth: -1
            property int corner: 1
            property bool collapsed: false
            property int collapsedSide: 1
            property real collapsedY: -99999 // unset
        }
    }

    IpcHandler {
        id: ipc
        target: "bpip"
        // Tuck into the right edge, capturing nothing until it comes back out.
        function tuck(): void {
            stage.frozen = true;
            if (stage.collapsed)
                return;
            stage.collapsedSide = 1;
            stage.collapsedY = stage.clampY(card.y);
            stage.collapsed = true;
            spring.launch(0, 0, true);
        }
        // (Not "show": qs ipc takes that word as its own command.)
        function untuck(): void {
            if (stage.collapsed)
                stage.expand();
        }
        function tucked(): bool {
            return stage.collapsed;
        }
        // Docked mode (SUPER+\ in keys.lua): tuck into the nearest edge, as
        // dragging it off would, or bring it back out. Pressed twice quickly,
        // it does what double-clicking the card does (largest size, and back),
        // bringing it out first if tucked; so a single press waits out
        // dockPress before acting.
        function dock(): void {
            if (!stage.entered || stage.closing)
                return;
            if (dockPress.running) {
                dockPress.stop();
                if (stage.collapsed)
                    stage.expand();
                stage.toggleMax();
                return;
            }
            dockPress.start();
        }
    }

    // SUPER+\ in keys.lua, bound with hl.dsp.global("quickshell:bpip-dock")
    GlobalShortcut {
        name: "bpip-dock"
        description: "Dock or undock the browser PiP"
        onPressed: ipc.dock()
    }

    Timer {
        id: dockPress
        interval: 300
        onTriggered: root.dockNow()
    }

    function dockNow() {
        if (!stage.entered || stage.closing)
            return;
        if (stage.collapsed) {
            stage.expand();
            return;
        }
        sizeAnim.stop();
        stage.collapsedSide = stage.edgeSide;
        stage.collapsedY = stage.clampY(card.y);
        stage.collapsed = true;
        spring.launch(0, 0, true);
        stage.remember();
    }

    // For testing without a mouse: hold the card so that `shown` (0-1) of it
    // is on screen at the right edge, then let it go at a speed, as a drag
    // would; or set its width.
    IpcHandler {
        target: "bpipdebug"
        function hold(shown: real): void {
            stage.held = true;
            spring.vx = 0;
            spring.vy = 0;
            card.x = stage.width - stage.cardW * shown;
        }
        function release(vx: real): void {
            stage.held = false;
            stage.settle(vx, 0);
        }
        // A hand resize to w, as dragging a corner would end.
        function width(w: real): void {
            stage.cardW = w;
            stage.resizedByHand();
        }
        // As a double-click.
        function doubleClick(): void {
            stage.toggleMax();
        }
        // Whether the card takes a press at (x, y) on the stage, and the tab's input region.
        function probe(x: real, y: real): string {
            const p = card.mapFromItem(stage, x, y);
            return JSON.stringify({ contains: card.contains(p), p: [p.x, p.y], grab: [tabGrab.x, tabGrab.y, tabGrab.width, tabGrab.height, tabGrab.visible] });
        }
        function state(): string {
            return JSON.stringify({ minW: stage.minW, maxW: stage.maxW, restoreW: stage.restoreW, sw: stage.width, sh: stage.height, ready: stage.ready, hasWindow: root.hasWindow, content: view.hasContent, screen: win.screen ? win.screen.name : null, entered: stage.entered, collapsed: stage.collapsed, frozen: stage.frozen, corner: stage.corner, x: card.x, y: card.y, w: stage.cardW, hasTab: stage.hasTab, tabT: stage.tabT, hovered: hover.hovered, tabHovered: tabHover.hovered, grips: stage.gripHovered, shown: stage.shown, capturing: capture.running, interval: capture.interval, source: [view.sourceSize.width, view.sourceSize.height], window: root.pipSelector, player: root.player ? root.player.dbusName : null });
        }
    }

    PanelWindow {
        id: win
        screen: root.displayScreen
        color: "transparent"
        // The whole screen, minus what bars reserve, so the corners sit clear
        // of them. Only the card takes clicks: see mask.
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        exclusionMode: ExclusionMode.Normal
        exclusiveZone: 0
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "browser-pip"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        // While it is being moved or resized the whole screen takes the
        // pointer, so a fast drag that gets ahead of the card (or past its
        // smallest or largest size) can't slip off onto what is underneath.
        mask: Region {
            item: !stage.entered ? nothing : stage.dragging || stage.resizing ? stage : card
            Region {
                item: tabGrab.visible ? tabGrab : nothing
                intersection: Intersection.Combine
            }
        }

        Item {
            id: nothing
            width: 0
            height: 0
        }

        Item {
            id: stage
            anchors.fill: parent

            readonly property real gap: 20
            // How much of it stays on screen when tucked away.
            readonly property real peek: 26
            // Tucked, every card looks the same as the smallest one does: a
            // strip `peek` wide and as tall as the smallest card. A bigger
            // card goes right off the edge, and that strip is a tab that pops
            // out from under it once little of it is left on screen (held
            // part way out, the card shows with the tab joined on, as on
            // iOS). A card about the smallest size is its own tab.
            readonly property real tabH: Math.round(minW / aspect)
            readonly property real tabFillet: 8
            readonly property bool hasTab: cardH - tabH >= 2 * (tabFillet + 4)
            readonly property int edgeSide: card.x + cardW / 2 > width / 2 ? 1 : -1
            readonly property bool dragging: drag.active || tabDrag.active
            readonly property bool tabWanted: hasTab && entered && !closing && cardW * shown < 40
            property real tabT: tabWanted ? 1 : 0
            Behavior on tabT {
                NumberAnimation {
                    duration: 260
                    easing.type: Easing.OutBack
                    easing.overshoot: 1.2
                }
            }
            // 0 top left, 1 top right, 2 bottom left, 3 bottom right.
            property int corner: 1
            property bool entered: false
            property bool collapsed: false
            // Tucked by a script: capture nothing until it is brought out.
            property bool frozen: false
            property bool closing: false
            property bool resizing: false
            // How many resize corners the pointer is over (0 or 1).
            property int gripHovered: 0
            property bool held: false
            property int collapsedSide: 1 // -1 left edge, 1 right edge
            property real collapsedY: gap
            // The video's shape, as the browser sized its window to it.
            readonly property real aspect: root.lastAspect
            // The smallest and largest sizes take the same share of the
            // screen as iPadOS's PiP does (measured on an iPad: 3.2% and
            // 22.5% of its area), so they suit any screen shape. The largest
            // also always fits with a gap all round.
            function widthForShare(share) {
                return Math.sqrt(share * width * height * aspect);
            }
            readonly property real minW: Math.round(Math.max(200, widthForShare(0.0323)))
            readonly property real maxW: Math.round(Math.max(minW, Math.min(widthForShare(0.2246), width - 2 * gap, (height - 2 * gap) * aspect)))
            // Starts as the last one was left (see `saved`), or at the
            // smallest size in the top-right corner; set once the screen's
            // size is known (until then, a stand-in).
            property real cardW: 400
            property bool sizedToScreen: false
            onMinWChanged: {
                if (!sizedToScreen && width > 0 && height > 0) {
                    sizedToScreen = true;
                    cardW = saved.width > 0 ? Math.max(minW, Math.min(maxW, saved.width)) : minW;
                    restoreW = saved.restoreWidth;
                    corner = saved.corner >= 0 && saved.corner <= 3 ? saved.corner : 1;
                    collapsedSide = saved.collapsedSide < 0 ? -1 : 1;
                    collapsedY = saved.collapsedY > -9999 ? clampY(saved.collapsedY) : gap;
                    collapsed = saved.collapsed;
                } else if (sizedToScreen && !sizeAnim.running) {
                    // The video's shape arrived after the first size was picked.
                    cardW = Math.max(minW, Math.min(maxW, cardW));
                }
            }
            // Saves how it is now for the next one, shortly after the last
            // change (a scroll resize is many). A script's tuck (frozen) is
            // not the user's choice, so it isn't saved as tucked.
            function remember() {
                saveSoon.restart();
            }
            Timer {
                id: saveSoon
                interval: 300
                onTriggered: {
                    saved.width = sizeAnim.running ? sizeAnim.to : stage.cardW;
                    saved.restoreWidth = stage.restoreW;
                    saved.corner = stage.corner;
                    if (!stage.frozen) {
                        saved.collapsed = stage.collapsed;
                        saved.collapsedSide = stage.collapsedSide;
                        saved.collapsedY = stage.collapsedY;
                    }
                    savedFile.writeAdapter();
                }
            }
            readonly property real cardH: Math.round(cardW / aspect)

            // Once there is a picture, and whenever the largest size changes
            // (another screen, another video shape), the hidden window is
            // sized to it: see root.fitWindow.
            onMaxWChanged: fitSoon.restart()
            Connections {
                target: view
                function onHasContentChanged() {
                    if (view.hasContent)
                        fitSoon.restart();
                }
            }
            Timer {
                id: fitSoon
                interval: 300
                onTriggered: {
                    if (stage.resizing)
                        restart();
                    else
                        root.fitWindow(stage.maxW);
                }
            }

            // ── Double-click to fill, double-click to go back ────────────
            // As on iPadOS: double-clicking grows it to its largest size,
            // remembering the size it was; double-clicking again goes back
            // to that size. Resizing it by hand makes the new size the one
            // to go back to. If that size is itself (nearly) the largest,
            // going back goes to the smallest instead.
            property real restoreW: -1
            function nearMax(w) {
                return w >= maxW - 0.15 * (maxW - minW);
            }
            function toggleMax() {
                if (!nearMax(cardW)) {
                    restoreW = cardW;
                    sizeTo(maxW);
                } else {
                    sizeTo(restoreW > 0 && !nearMax(restoreW) ? restoreW : minW);
                }
                remember();
            }
            function sizeTo(w) {
                sizeAnim.stop();
                sizeAnim.from = cardW;
                sizeAnim.to = Math.max(minW, Math.min(maxW, w));
                sizeAnim.start();
            }
            // A hand resize ended: that size is the one to go back to.
            function resizedByHand() {
                restoreW = cardW;
                remember();
            }
            NumberAnimation {
                id: sizeAnim
                target: stage
                property: "cardW"
                duration: 420
                easing.type: Easing.OutBack
                easing.overshoot: 0.7
            }

            // How much of the card is on screen (0-1): it blurs and dims
            // into a wash of colour as it goes off the edge, as iOS's does.
            readonly property real shown: {
                const over = Math.max(card.x + cardW - width, -card.x, 0);
                return Math.max(0, Math.min(1, (cardW - over) / cardW));
            }

            function cornerX(c) {
                return c % 2 === 0 ? gap : width - cardW - gap;
            }
            function cornerY(c) {
                return c < 2 ? gap : height - cardH - gap;
            }
            function restX() {
                if (collapsed) {
                    const p = hasTab ? 0 : peek;
                    return collapsedSide > 0 ? width - p : p - cardW;
                }
                return cornerX(corner);
            }
            function restY() {
                return collapsed ? collapsedY : cornerY(corner);
            }
            // Where a tucked card can sit: one with a tab may go past the top
            // or bottom as far as keeps its tab on screen.
            function clampY(y) {
                const m = hasTab ? (cardH - tabH) / 2 : 0;
                return Math.max(gap - m, Math.min(height - cardH - gap + m, y));
            }

            // Slide in from just past the edge: the right-hand one, or the
            // one it was last tucked into (then only as far as its strip).
            function enter() {
                if (entered)
                    return;
                const side = collapsed ? collapsedSide : 1;
                card.y = restY();
                if (collapsed && hasTab) {
                    // Already off the edge, where it rests: only its tab
                    // pops out. A push in would carry the card on screen.
                    card.x = restX();
                    entered = true;
                    spring.launch(0, 0);
                    return;
                }
                card.x = side > 0 ? width + 12 : -cardW - 12;
                entered = true;
                spring.launch(-side * (collapsed ? 400 : 1500), 0);
            }

            // Where the card goes when a drag (or flick, or resize) ends: aim
            // at where it would coast to, as iOS does. Mostly off the edge
            // there, it tucks away on that edge; otherwise it goes to the
            // corner nearest that spot. The same rule pulls a tucked one
            // back out once it is dragged (or flicked) far enough.
            function settle(vx, vy) {
                const px = card.x + vx * 0.15;
                const overRight = px + cardW - width;
                const overLeft = -px;
                if (Math.max(overRight, overLeft) > cardW * 0.5) {
                    collapsedSide = overRight > overLeft ? 1 : -1;
                    collapsedY = clampY(card.y + vy * 0.08);
                    collapsed = true;
                } else {
                    const cx = card.x + cardW / 2 + vx * 0.18;
                    const cy = card.y + cardH / 2 + vy * 0.18;
                    corner = (cx < width / 2 ? 0 : 1) + (cy < height / 2 ? 0 : 2);
                    collapsed = false;
                    frozen = false;
                }
                spring.launch(vx, vy);
                remember();
            }
            function expand() {
                const top = collapsedY + cardH / 2 < height / 2;
                corner = (collapsedSide > 0 ? 1 : 0) + (top ? 0 : 2);
                collapsed = false;
                frozen = false;
                spring.launch(-collapsedSide * 900, 0);
                remember();
            }
            function close() {
                closing = true;
                if (root.pipSurface)
                    root.pipSurface.close();
                quitSoon.start();
            }

            // Once there is a window, slide in: a moment later, so it has
            // drawn itself and been captured.
            readonly property bool ready: root.hasWindow && root.parked && width > 0 && height > 0
            onReadyChanged: {
                if (ready)
                    enterSoon.start();
            }
            Timer {
                id: enterSoon
                interval: 250
                onTriggered: stage.enter()
            }

            // ── The spring ───────────────────────────────────────────────
            // The card is moved by hand: a damped spring pulled toward its
            // resting place, starting from the speed it was let go with, so a
            // throw carries through into the corner and settles with a little
            // overshoot instead of stopping dead and easing over.
            QtObject {
                id: spring
                // Roughly how long it takes to get there (s), and how much it
                // overshoots: 1 is none, lower bounces more.
                readonly property real response: 0.38
                readonly property real damping: 0.74
                // A tuck nobody threw (SUPER+\, or a script): its overshoot
                // grows with how far it goes, and at 0.74 a big card's would
                // carry its tab off screen, so these barely bounce.
                readonly property real gentleDamping: 0.85
                // What this movement uses: set by each launch.
                property real dampingNow: damping
                property real vx: 0
                property real vy: 0
                property bool resting: false

                function launch(fromVx, fromVy, gentle) {
                    dampingNow = gentle ? gentleDamping : damping;
                    const limit = 7000;
                    vx = Math.max(-limit, Math.min(limit, fromVx));
                    vy = Math.max(-limit, Math.min(limit, fromVy));
                    resting = false;
                }
            }
            // Anything that moves the resting place (resizing, the screen
            // changing, tucking away) sets it moving again.
            readonly property real targetX: restX()
            readonly property real targetY: restY()
            onTargetXChanged: spring.resting = false
            onTargetYChanged: spring.resting = false

            FrameAnimation {
                running: stage.entered && !stage.dragging && !stage.resizing && !stage.held && (!spring.resting || sizeAnim.running)
                onTriggered: {
                    // Growing or shrinking from a double-click: its corner
                    // stays pinned where it is.
                    if (sizeAnim.running) {
                        card.x = stage.targetX;
                        card.y = stage.targetY;
                        spring.vx = 0;
                        spring.vy = 0;
                        return;
                    }
                    const k = Math.pow(2 * Math.PI / spring.response, 2);
                    const c = 4 * Math.PI * spring.dampingNow / spring.response;
                    const steps = 4;
                    const dt = Math.min(frameTime, 1 / 20) / steps;
                    let x = card.x, y = card.y, vx = spring.vx, vy = spring.vy;
                    for (let i = 0; i < steps; i++) {
                        vx += (-k * (x - stage.targetX) - c * vx) * dt;
                        vy += (-k * (y - stage.targetY) - c * vy) * dt;
                        x += vx * dt;
                        y += vy * dt;
                    }
                    const still = Math.abs(x - stage.targetX) < 0.3 && Math.abs(y - stage.targetY) < 0.3 && Math.abs(vx) < 6 && Math.abs(vy) < 6;
                    card.x = still ? stage.targetX : x;
                    card.y = still ? stage.targetY : y;
                    spring.vx = still ? 0 : vx;
                    spring.vy = still ? 0 : vy;
                    spring.resting = still;
                }
            }

            // ── Capturing ────────────────────────────────────────────────
            // Full speed while it can be seen properly; tucked away, a couple
            // of frames a second is plenty for a blur of colour; tucked by a
            // script, nothing (it keeps the last frame's colours).
            readonly property bool tuckedAtRest: collapsed && spring.resting && !dragging && !held
            Timer {
                id: capture
                interval: stage.tuckedAtRest ? 500 : Math.round(1000 / root.fps)
                repeat: true
                triggeredOnStart: true
                running: root.hasWindow && root.parked && !root.recapturing && !stage.closing && !(stage.frozen && stage.tuckedAtRest)
                onTriggered: view.captureFrame()
            }

            // ── The card ─────────────────────────────────────────────────
            Item {
                id: card
                width: stage.cardW
                height: stage.cardH
                visible: stage.entered
                opacity: stage.closing ? 0 : 1
                scale: stage.closing ? 0.85 : 1
                Behavior on opacity {
                    NumberAnimation {
                        duration: 160
                    }
                }
                Behavior on scale {
                    NumberAnimation {
                        duration: 160
                        easing.type: Easing.OutCubic
                    }
                }

                // Soft shadow, a little below, as if it floats over the screen.
                RectangularShadow {
                    anchors.fill: frame
                    radius: frame.radius
                    // Off the edge behind a tab, its shadow mustn't show.
                    opacity: 1 - stage.tabT
                    offset: Qt.vector2d(0, 6)
                    blur: 24
                    spread: 0
                    color: Qt.rgba(0, 0, 0, 0.32)
                }

                // The tab, under the card: drawn for the right-hand edge and
                // mirrored for the left. Its body sticks out past the card's
                // edge; above and below it, concave fillets blend it into the
                // card, and it reaches under the card's rounded corners so a
                // card only a little taller still meets it without a gap.
                Item {
                    width: card.width
                    height: card.height
                    transform: Scale {
                        origin.x: card.width / 2
                        xScale: stage.edgeSide
                    }

                    Item {
                        id: tab
                        readonly property real r: frame.radius
                        readonly property real f: stage.tabFillet
                        readonly property real out: stage.peek
                        // 1 with none of the card on screen, 0 once 12px of it is.
                        readonly property real docked: Math.max(0, Math.min(1, 1 - card.width * stage.shown / 12))
                        width: out + 18
                        height: stage.tabH + 2 * f
                        x: -out * stage.tabT
                        y: Math.round((card.height - height) / 2)
                        visible: stage.hasTab && stage.tabT > 0.001

                        RectangularShadow {
                            y: tab.f
                            width: tab.width
                            height: stage.tabH
                            radius: tab.r
                            offset: Qt.vector2d(0, 6)
                            blur: 24
                            color: Qt.rgba(0, 0, 0, 0.32)
                        }

                        // The card's own wash, carried on under the tab.
                        Item {
                            id: tabWashSrc
                            width: tab.width
                            height: tab.height
                            Item {
                                y: -tab.y
                                width: tab.out + card.width
                                height: card.height
                                MultiEffect {
                                    anchors.fill: parent
                                    source: tiny
                                    blurEnabled: true
                                    blur: 1
                                    blurMax: 64
                                    blurMultiplier: 1.5
                                    saturation: -0.15
                                    autoPaddingEnabled: false
                                    // Mirrored back, so the left-edge tab
                                    // shows the picture's right edge.
                                    transform: Scale {
                                        origin.x: (tab.out + card.width) / 2
                                        xScale: stage.edgeSide
                                    }
                                }
                                Rectangle {
                                    anchors.fill: parent
                                    color: "#3a3a3d"
                                    opacity: 0.5 * Math.max(0, Math.min(1, (1 - stage.shown) / 0.6))
                                }
                                // The light from above: the card's own
                                // while any of the card shows, so the
                                // two meet without a seam; docked (the
                                // card all off the edge), over the tab's
                                // height, as on the smallest card.
                                Rectangle {
                                    anchors.fill: parent
                                    opacity: Math.max(0, Math.min(1, (1 - stage.shown) / 0.6)) * (1 - tab.docked)
                                    gradient: Gradient {
                                        GradientStop {
                                            position: 0
                                            color: Qt.rgba(1, 1, 1, 0.10)
                                        }
                                        GradientStop {
                                            position: 0.6
                                            color: Qt.rgba(1, 1, 1, 0)
                                        }
                                    }
                                }
                                Rectangle {
                                    y: tab.y + tab.f
                                    width: parent.width
                                    height: stage.tabH
                                    opacity: Math.max(0, Math.min(1, (1 - stage.shown) / 0.6)) * tab.docked
                                    gradient: Gradient {
                                        GradientStop {
                                            position: 0
                                            color: Qt.rgba(1, 1, 1, 0.10)
                                        }
                                        GradientStop {
                                            position: 0.6
                                            color: Qt.rgba(1, 1, 1, 0)
                                        }
                                    }
                                }
                            }
                        }
                        ShaderEffectSource {
                            id: tabWash
                            width: tab.width
                            height: tab.height
                            sourceItem: tabWashSrc
                            hideSource: true
                            visible: false
                        }

                        Shape {
                            anchors.fill: parent
                            preferredRendererType: Shape.CurveRenderer
                            ShapePath {
                                strokeColor: Qt.rgba(1, 1, 1, 0.08)
                                strokeWidth: 1
                                fillColor: "#3a3a3d"
                                fillItem: tabWash
                                startX: tab.width
                                startY: 0
                                PathLine { x: tab.out; y: 0 }
                                PathArc { x: tab.out - tab.f; y: tab.f; radiusX: tab.f; radiusY: tab.f; direction: PathArc.Clockwise }
                                PathLine { x: tab.r; y: tab.f }
                                PathArc { x: 0; y: tab.f + tab.r; radiusX: tab.r; radiusY: tab.r; direction: PathArc.Counterclockwise }
                                PathLine { x: 0; y: tab.height - tab.f - tab.r }
                                PathArc { x: tab.r; y: tab.height - tab.f; radiusX: tab.r; radiusY: tab.r; direction: PathArc.Counterclockwise }
                                PathLine { x: tab.out - tab.f; y: tab.height - tab.f }
                                PathArc { x: tab.out; y: tab.height; radiusX: tab.f; radiusY: tab.f; direction: PathArc.Clockwise }
                                PathLine { x: tab.width; y: tab.height }
                                PathLine { x: tab.width; y: 0 }
                            }
                        }

                        // The chevron, pointing the way it comes out.
                        Item {
                            width: 12
                            height: 26
                            x: tab.out / 2 - width / 2 + 1
                            anchors.verticalCenter: parent.verticalCenter
                            Repeater {
                                model: [-1, 1]
                                Rectangle {
                                    required property var modelData
                                    width: 4
                                    height: 16
                                    radius: 2
                                    color: "#e5e5ea"
                                    antialiasing: true
                                    x: parent.width / 2 - width / 2
                                    y: parent.height / 2 - height / 2 + modelData * 5.6
                                    rotation: modelData * -32
                                }
                            }
                        }
                    }
                }

                ClippingRectangle {
                    id: frame
                    anchors.fill: parent
                    radius: 18
                    color: "#111114"
                    // No edge where the tab joins on: it fades while the tab is out.
                    border.color: Qt.rgba(1, 1, 1, 0.08 * (1 - stage.tabT))
                    border.width: 1

                    ScreencopyView {
                        id: view
                        anchors.fill: parent
                        captureSource: root.recapturing ? null : root.pipSurface
                        live: false
                        paintCursor: false
                        // A capture fails when the window changes size (see
                        // root.fitWindow), and loses its picture: start a new one.
                        onStopped: root.recapture()
                        onHasContentChanged: {
                            if (!hasContent && root.seenPicture)
                                root.recapture();
                        }
                        onSourceSizeChanged: {
                            if (sourceSize.width > 0 && sourceSize.height > 0) {
                                root.lastAspect = sourceSize.width / sourceSize.height;
                                root.seenPicture = true;
                            }
                        }
                    }

                    // Off the edge, the picture melts into a wash of its own
                    // colours: fully once half of it is off, clearing as it
                    // comes back on. It slides off as it is, never squeezed.
                    readonly property real wash: Math.max(0, Math.min(1, (1 - stage.shown) / 0.5))
                    // Blur is measured in pixels of what is blurred: on the
                    // full-size capture (1920 wide) even the widest is a few
                    // percent of the picture, and squeezed into the strip,
                    // nothing. So two layers: just off the edge, a light blur
                    // of the full picture (smooth, no blockiness); further
                    // off, fading in over it, a heavy blur of a tiny copy,
                    // where the widest blur is most of the picture.
                    readonly property real coarse: Math.max(0, Math.min(1, (wash - 0.3) / 0.45))
                    MultiEffect {
                        anchors.fill: parent
                        source: view
                        visible: frame.wash > 0.005 && frame.coarse < 0.995
                        blurEnabled: true
                        blur: Math.min(1, frame.wash / 0.6)
                        blurMax: 64
                        autoPaddingEnabled: false
                    }
                    ShaderEffectSource {
                        id: tiny
                        sourceItem: view
                        textureSize: Qt.size(128, 72)
                        live: frame.coarse > 0.005
                        hideSource: false
                        smooth: true
                        visible: false
                    }
                    MultiEffect {
                        anchors.fill: parent
                        source: tiny
                        opacity: frame.coarse
                        visible: frame.coarse > 0.005
                        blurEnabled: true
                        blur: 1
                        blurMax: 64
                        blurMultiplier: 1.5
                        saturation: -0.15
                        autoPaddingEnabled: false
                    }
                    Rectangle {
                        anchors.fill: parent
                        color: "#3a3a3d"
                        opacity: 0.5 * Math.max(0, Math.min(1, (1 - stage.shown) / 0.6))
                    }
                    // A soft light from above, as on iOS's tucked tab.
                    Rectangle {
                        anchors.fill: parent
                        opacity: Math.max(0, Math.min(1, (1 - stage.shown) / 0.6))
                        gradient: Gradient {
                            GradientStop {
                                position: 0
                                color: Qt.rgba(1, 1, 1, 0.10)
                            }
                            GradientStop {
                                position: 0.6
                                color: Qt.rgba(1, 1, 1, 0)
                            }
                        }
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: !view.hasContent && !root.seenPicture
                        text: "waiting for the picture…"
                        color: "#8e8e93"
                        font.pixelSize: 14
                    }

                    // The chevron on the strip left on screen when tucked,
                    // pointing the way it comes out.
                    Item {
                        width: 12
                        height: 26
                        x: stage.collapsedSide > 0 ? stage.peek / 2 - width / 2 + 1 : parent.width - stage.peek / 2 - width / 2 - 1
                        anchors.verticalCenter: parent.verticalCenter
                        opacity: stage.collapsed && !stage.hasTab ? Math.max(0, Math.min(1, (0.3 - stage.shown) / 0.2)) : 0
                        visible: opacity > 0
                        Repeater {
                            model: [-1, 1]
                            Rectangle {
                                required property var modelData
                                // One stroke each from the point to the top and bottom.
                                width: 4
                                height: 16
                                radius: 2
                                color: "#e5e5ea"
                                antialiasing: true
                                x: parent.width / 2 - width / 2
                                y: parent.height / 2 - height / 2 + modelData * 5.6
                                rotation: modelData * stage.collapsedSide * -32
                            }
                        }
                    }

                    // What is playing, bottom left.
                    Rectangle {
                        x: 10
                        y: parent.height - height - 10
                        height: 22
                        width: Math.min(label.implicitWidth + 20, parent.width - 20)
                        radius: 11
                        color: Qt.rgba(0, 0, 0, 0.45)
                        visible: label.text !== ""
                        opacity: (hover.hovered || stage.dragging || stage.resizing) && !stage.collapsed ? 1 : 0
                        Behavior on opacity {
                            NumberAnimation {
                                duration: 150
                            }
                        }
                        Text {
                            id: label
                            x: 10
                            width: parent.width - 20
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.player ? root.player.trackTitle : ""
                            elide: Text.ElideRight
                            color: "white"
                            font.pixelSize: 12
                        }
                    }

                    // Back 10 s, play/pause, forward 10 s, in the middle,
                    // through the browser's MPRIS player.
                    Row {
                        id: controls
                        anchors.centerIn: parent
                        spacing: 18
                        opacity: hover.hovered && root.player && !stage.dragging && !stage.resizing && !stage.collapsed ? 1 : 0
                        visible: opacity > 0
                        Behavior on opacity {
                            NumberAnimation {
                                duration: 150
                            }
                        }
                        Repeater {
                            model: ["back", "play", "forward"]
                            Rectangle {
                                id: control
                                required property string modelData
                                readonly property bool big: modelData === "play"
                                width: big ? 48 : 36
                                height: width
                                radius: width / 2
                                anchors.verticalCenter: parent.verticalCenter
                                color: controlHover.hovered ? Qt.rgba(0.25, 0.25, 0.27, 0.9) : Qt.rgba(0, 0, 0, 0.5)
                                enabled: big ? !!root.player && root.player.canTogglePlaying : !!root.player && root.player.canSeek
                                opacity: enabled ? 1 : 0.4
                                Behavior on color {
                                    ColorAnimation {
                                        duration: 120
                                    }
                                }
                                Text {
                                    anchors.centerIn: parent
                                    // Nerd Font glyphs: play, pause, rewind-10, fast-forward-10.
                                    text: control.big ? (root.player && root.player.isPlaying ? "\u{F03E4}" : "\u{F040A}") : control.modelData === "back" ? "\u{F0D2A}" : "\u{F0D71}"
                                    font.family: "Symbols Nerd Font"
                                    font.pixelSize: control.big ? 26 : 20
                                    color: "white"
                                }
                                HoverHandler {
                                    id: controlHover
                                    cursorShape: Qt.PointingHandCursor
                                }
                                TapHandler {
                                    gesturePolicy: TapHandler.ReleaseWithinBounds
                                    onTapped: {
                                        if (control.big)
                                            root.player.togglePlaying();
                                        else
                                            root.player.seek(control.modelData === "back" ? -10 : 10);
                                    }
                                }
                            }
                        }
                    }

                    // Back to the tab, top right: still playing, there.
                    Rectangle {
                        x: parent.width - width - 10
                        y: 10
                        width: 28
                        height: 28
                        radius: 14
                        color: returnHover.hovered ? Qt.rgba(0.25, 0.25, 0.27, 0.9) : Qt.rgba(0, 0, 0, 0.5)
                        opacity: hover.hovered && !stage.dragging && !stage.resizing && !stage.collapsed ? 1 : 0
                        visible: opacity > 0
                        Behavior on opacity {
                            NumberAnimation {
                                duration: 150
                            }
                        }
                        Behavior on color {
                            ColorAnimation {
                                duration: 120
                            }
                        }
                        Text {
                            anchors.centerIn: parent
                            text: "\u{F03CB}" // nf-md-open_in_app
                            font.family: "Symbols Nerd Font"
                            font.pixelSize: 16
                            color: "white"
                        }
                        HoverHandler {
                            id: returnHover
                            cursorShape: Qt.PointingHandCursor
                        }
                        TapHandler {
                            onTapped: root.backToTab()
                        }
                    }

                    // Close: shuts the PiP window, which pauses the video.
                    Rectangle {
                        id: closeButton
                        x: 10
                        y: 10
                        width: 28
                        height: 28
                        radius: 14
                        color: closeHover.hovered ? Qt.rgba(0.25, 0.25, 0.27, 0.9) : Qt.rgba(0, 0, 0, 0.5)
                        opacity: hover.hovered && !stage.dragging && !stage.resizing && !stage.collapsed ? 1 : 0
                        visible: opacity > 0
                        Behavior on opacity {
                            NumberAnimation {
                                duration: 150
                            }
                        }
                        Behavior on color {
                            ColorAnimation {
                                duration: 120
                            }
                        }
                        // Drawn as two strokes so it sits dead centre.
                        Repeater {
                            model: [45, -45]
                            Rectangle {
                                required property var modelData
                                anchors.centerIn: parent
                                width: 12
                                height: 2
                                radius: 1
                                color: "white"
                                rotation: modelData
                                antialiasing: true
                            }
                        }
                        HoverHandler {
                            id: closeHover
                            cursorShape: Qt.PointingHandCursor
                        }
                        TapHandler {
                            onTapped: stage.close()
                        }
                    }
                }

                HoverHandler {
                    id: hover
                }

                // Drags move it wherever it is, tucked or not: a tucked one
                // follows your finger out from the edge.
                // (Off while the pointer is on a corner, so pressing there
                // resizes instead: see the grips below.)
                DragHandler {
                    id: drag
                    target: card
                    dragThreshold: 4
                    enabled: active || stage.collapsed || stage.gripHovered <= 0
                    onActiveChanged: {
                        if (active) {
                            sizeAnim.stop();
                            spring.vx = 0;
                            spring.vy = 0;
                        } else {
                            stage.settle(centroid.velocity.x, centroid.velocity.y);
                        }
                    }
                }

                // Clicking the tucked strip brings it out.
                TapHandler {
                    enabled: stage.collapsed
                    onTapped: stage.expand()
                }
                // Double-click: largest size, and back. (A separate handler,
                // off while tucked, so the click that brings it out can't
                // count as the first half of a double-click.)
                TapHandler {
                    enabled: !stage.collapsed && !stage.closing
                    onDoubleTapped: stage.toggleMax()
                }

                // Scroll to resize, keeping it in its corner.
                WheelHandler {
                    enabled: !stage.collapsed
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    onWheel: event => {
                        const step = event.angleDelta.y !== 0 ? event.angleDelta.y : event.pixelDelta.y * 4;
                        sizeAnim.stop();
                        stage.cardW = Math.max(stage.minW, Math.min(stage.maxW, stage.cardW + step * 0.25));
                        stage.resizedByHand();
                    }
                }

                // Drag a corner to resize: the opposite corner stays put, and
                // the picture keeps its shape. The move drag above is off
                // while the pointer is on one, so it can't take the press.
                Repeater {
                    model: [0, 1, 2, 3] // as the corners: top left, top right, bottom left, bottom right
                    Item {
                        id: grip
                        required property int modelData
                        readonly property int sx: modelData % 2 === 0 ? -1 : 1
                        readonly property int sy: modelData < 2 ? -1 : 1
                        width: 22
                        height: 22
                        x: sx < 0 ? 0 : card.width - width
                        y: sy < 0 ? 0 : card.height - height
                        enabled: !stage.collapsed && stage.entered

                        HoverHandler {
                            cursorShape: grip.sx === grip.sy ? Qt.SizeFDiagCursor : Qt.SizeBDiagCursor
                            onHoveredChanged: stage.gripHovered += hovered ? 1 : -1
                        }
                        DragHandler {
                            id: gripDrag
                            target: null
                            dragThreshold: 2
                            grabPermissions: PointerHandler.CanTakeOverFromAnything
                            property real startW: 0
                            property real anchorX: 0
                            property real anchorY: 0
                            onActiveChanged: {
                                if (active) {
                                    sizeAnim.stop();
                                    spring.vx = 0;
                                    spring.vy = 0;
                                    startW = stage.cardW;
                                    anchorX = grip.sx > 0 ? card.x : card.x + card.width;
                                    anchorY = grip.sy > 0 ? card.y : card.y + card.height;
                                    stage.resizing = true;
                                } else {
                                    stage.resizing = false;
                                    stage.resizedByHand();
                                    stage.settle(0, 0);
                                }
                            }
                            onCentroidChanged: {
                                if (!active)
                                    return;
                                const dx = centroid.scenePosition.x - centroid.scenePressPosition.x;
                                const dy = centroid.scenePosition.y - centroid.scenePressPosition.y;
                                // Big enough to reach the pointer both ways, so
                                // the corner keeps up with it (an average lagged
                                // half behind a sideways drag).
                                const byX = startW + grip.sx * dx;
                                const byY = startW + grip.sy * dy * stage.aspect;
                                const w = Math.max(stage.minW, Math.min(stage.maxW, Math.max(byX, byY)));
                                stage.cardW = w;
                                card.x = grip.sx > 0 ? anchorX : anchorX - w;
                                card.y = grip.sy > 0 ? anchorY : anchorY - Math.round(w / stage.aspect);
                            }
                        }
                    }
                }
            }

            // Grabbing the tab: its own item, as presses outside the card's
            // box don't reach the card. It drags the card, or a click brings
            // it out. It stays while a drag that started on it goes on, even
            // once the tab has gone back under the card.
            Item {
                id: tabGrab
                visible: (stage.entered && tab.visible) || tabDrag.active
                x: Math.round(stage.edgeSide > 0 ? card.x - stage.peek * stage.tabT : card.x + card.width - stage.peek + stage.peek * stage.tabT)
                y: Math.round(card.y + (card.height - stage.tabH) / 2)
                width: stage.peek
                height: stage.tabH

                HoverHandler {
                    id: tabHover
                }
                // Moves the card by hand, from screen positions: this item
                // moves with the card, so a drag measured in its own
                // coordinates would feed back on itself.
                DragHandler {
                    id: tabDrag
                    target: null
                    dragThreshold: 4
                    property real startX: 0
                    property real startY: 0
                    onActiveChanged: {
                        if (active) {
                            sizeAnim.stop();
                            spring.vx = 0;
                            spring.vy = 0;
                            startX = card.x;
                            startY = card.y;
                        } else {
                            stage.settle(centroid.velocity.x, centroid.velocity.y);
                        }
                    }
                    onCentroidChanged: {
                        if (!active)
                            return;
                        card.x = startX + centroid.scenePosition.x - centroid.scenePressPosition.x;
                        card.y = startY + centroid.scenePosition.y - centroid.scenePressPosition.y;
                    }
                }
                TapHandler {
                    onTapped: stage.expand()
                }
            }
        }
    }
}
