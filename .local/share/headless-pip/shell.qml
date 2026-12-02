// headless-pip: a live picture-in-picture of an invisible (headless) monitor,
// in the style of iOS's PiP. Started and stopped by headless-run.
//
//   qs -p ~/.local/share/headless-pip/shell.qml
//
// Environment:
//   HRUN_OUTPUT      the monitor to show (default "hrun")
//   HRUN_PIP_FPS     how often the picture updates (default 30)
//   HRUN_PIP_SCREEN  which real monitor to show it on (default: the focused one)
//   HRUN_SCRIPT      headless-run itself, for the close button (default: on PATH)
//
// It stays hidden until the monitor has a window on it, then slides in from
// the right-hand edge into the top-right corner.
//
// Drag it about and throw it: it springs into the nearest corner (the one it
// was thrown toward), carrying the speed it was let go with. Drag or flick it
// past the left or right edge and it tucks away, leaving a strip of itself on
// that edge: blurred to a wash of the picture's colours, with a chevron. Drag
// the strip to pull it back out (it follows your finger, and comes into focus
// as it comes on screen), or click it. Drag a corner, or scroll over it, to
// resize. The X closes the windows on the monitor and removes it
// (headless-run --close).
//
// Tucked by hand it keeps capturing, slowly (2 a second), for the colours.
// Scripts can tuck it so it captures nothing at all, e.g. while performance is
// being measured, and bring it back (headless-run --pip tuck|show):
//   qs ipc --pid PID call pip tuck|untuck|tucked

import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Widgets

ShellRoot {
    id: root

    readonly property string sourceName: Quickshell.env("HRUN_OUTPUT") || "hrun"
    readonly property int fps: Math.max(1, parseInt(Quickshell.env("HRUN_PIP_FPS") || "30"))
    readonly property string script: Quickshell.env("HRUN_SCRIPT") || "headless-run"

    function screenNamed(name) {
        for (const s of Quickshell.screens)
            if (s.name === name)
                return s;
        return null;
    }

    readonly property var sourceScreen: screenNamed(sourceName)

    // Chosen once at start, so the PiP stays put when focus moves between
    // monitors; falls back to any real monitor if that one goes away.
    property string displayName: ""
    readonly property var displayScreen: {
        const chosen = screenNamed(displayName);
        if (chosen)
            return chosen;
        for (const s of Quickshell.screens)
            if (s.name !== sourceName)
                return s;
        return null;
    }

    Component.onCompleted: {
        const wanted = Quickshell.env("HRUN_PIP_SCREEN") || (Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : "");
        displayName = wanted !== sourceName ? wanted : "";
    }

    // ── Waiting for something to show ────────────────────────────────────
    // Nothing appears until a window is on the monitor: before that there is
    // only an empty black screen to look at.
    property bool hasWindow: false
    Process {
        id: clients
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    if (JSON.parse(text).some(c => c.workspace && c.workspace.name === root.sourceName))
                        root.hasWindow = true;
                } catch (e) {}
            }
        }
    }
    Timer {
        interval: 250
        repeat: true
        triggeredOnStart: true
        running: !root.hasWindow
        onTriggered: {
            if (!clients.running)
                clients.running = true;
        }
    }

    // How the last one was left, so the next starts the same: its size (and
    // the size a double-click goes back to), its corner, and whether it was
    // tucked away, on which edge and how high.
    FileView {
        id: savedFile
        path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/headless-pip.json"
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
        target: "pip"
        // Tuck into the right edge, capturing nothing until it comes back out.
        function tuck(): void {
            stage.frozen = true;
            if (stage.collapsed)
                return;
            stage.collapsedSide = 1;
            stage.collapsedY = stage.clampY(card.y);
            stage.collapsed = true;
            spring.launch(0, 0);
        }
        // (Not "show": qs ipc takes that word as its own command.)
        function untuck(): void {
            if (stage.collapsed)
                stage.expand();
        }
        function tucked(): bool {
            return stage.collapsed;
        }
    }

    // For testing without a mouse: hold the card so that `shown` (0-1) of it
    // is on screen at the right edge, then let it go at a speed, as a drag
    // would; or set its width.
    IpcHandler {
        target: "pipdebug"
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
            return JSON.stringify({ minW: stage.minW, maxW: stage.maxW, restoreW: stage.restoreW, sw: stage.width, sh: stage.height, ready: stage.ready, hasWindow: root.hasWindow, content: view.hasContent, screen: win.screen ? win.screen.name : null, entered: stage.entered, collapsed: stage.collapsed, frozen: stage.frozen, corner: stage.corner, x: card.x, y: card.y, w: stage.cardW, hasTab: stage.hasTab, tabT: stage.tabT, hovered: hover.hovered, tabHovered: tabHover.hovered, grips: stage.gripHovered, shown: stage.shown, capturing: capture.running, interval: capture.interval });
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
        WlrLayershell.namespace: "headless-pip"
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
            readonly property real aspect: root.sourceScreen && root.sourceScreen.height > 0 ? root.sourceScreen.width / root.sourceScreen.height : 16 / 9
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
                Quickshell.execDetached([root.script, "--close", root.sourceName]);
            }

            // Once there is a window, slide in: a moment later, so it has
            // drawn itself and been captured.
            readonly property bool ready: root.hasWindow && width > 0 && height > 0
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
                property real vx: 0
                property real vy: 0
                property bool resting: false

                function launch(fromVx, fromVy) {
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
                    const c = 4 * Math.PI * spring.damping / spring.response;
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
                running: root.hasWindow && !stage.closing && root.sourceScreen !== null && !(stage.frozen && stage.tuckedAtRest)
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
                        captureSource: root.sourceScreen
                        live: false
                        paintCursor: false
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
                        visible: !view.hasContent
                        text: root.sourceScreen ? "waiting for " + root.sourceName + "…" : "no monitor called " + root.sourceName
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

                    // Which monitor this is, bottom left.
                    Rectangle {
                        x: 10
                        y: parent.height - height - 10
                        height: 22
                        width: label.implicitWidth + 24
                        radius: 11
                        color: Qt.rgba(0, 0, 0, 0.45)
                        opacity: (hover.hovered || stage.dragging || stage.resizing) && !stage.collapsed ? 1 : 0
                        Behavior on opacity {
                            NumberAnimation {
                                duration: 150
                            }
                        }
                        Rectangle {
                            x: 9
                            anchors.verticalCenter: parent.verticalCenter
                            width: 6
                            height: 6
                            radius: 3
                            color: "#ff453a"
                        }
                        Text {
                            id: label
                            x: 19
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.sourceName
                            color: "white"
                            font.pixelSize: 12
                        }
                    }

                    // Close: shuts the windows on the monitor and removes it.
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
