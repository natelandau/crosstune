import CrosstuneVocabulary
import SwiftUI

/// The animations and timings every iPhone control shares.
package enum Motion {
    package static let press: Animation = .linear(duration: 0.1)
    package static let state: Animation = .snappy(duration: 0.2)
    package static let springCurve = Spring(duration: 0.3, bounce: 0.3)
    package static let spring: Animation = .spring(springCurve)
    package static let reducedFade: Animation = .easeInOut(duration: 0.2)
    package static let workingDelay: Duration = .milliseconds(300)
    package static let doneHold: Duration = .seconds(1)
    package static let repeatDelay: Duration = .milliseconds(500)
    package static let repeatInterval: Duration = .milliseconds(100)
    /// How long a status ring takes to draw itself closed.
    package static let drawDuration: Duration = .milliseconds(350)
    /// A status ring drawing itself closed, at an even pace.
    package static let draw: Animation = .linear(duration: drawDuration.seconds)
    /// How long a chart takes to draw in or move to new values, the same length as the web's charts.
    package static let chartDrawDuration: Duration = .milliseconds(700)
    /// A chart drawing in from its baseline or moving to new values, the same curve as the web's
    /// charts.
    package static let chartDraw: Animation = .timingCurve(0.32, 0.72, 0, 1, duration: chartDrawDuration.seconds)

    /// A failed button's sideways shake: the offsets it visits in turn, ending at rest, spread
    /// evenly over `shakeDuration`.
    package static let shakeOffsets: [CGFloat] = [-4, 4, -3, 2, 0]
    package static let shakeDuration: Duration = .milliseconds(250)

    /// A long ease-out for content arriving on screen, such as a walkthrough step. Use it so
    /// arrivals decelerate into place.
    package static let entrance: Animation = .timingCurve(0.16, 1, 0.3, 1, duration: entranceDuration.seconds)

    /// How long `entrance` runs. Wait this long for an arrival to land before the next step.
    package static let entranceDuration: Duration = .milliseconds(800)

    /// The lock screen leaving once the person unlocks the app: it grows a little as it fades, as
    /// the system's own unlock does, so the app seems to come forward from beneath it.
    package static let unlock: Animation = .easeOut(duration: 0.35)

    /// How large the lock screen gets as it fades out.
    package static let unlockScale: CGFloat = 1.08

    /// A short ease-in for content leaving the screen. Use it for departures so they finish
    /// before the next arrival starts.
    package static let exit: Animation = .timingCurve(0.5, 0, 0.75, 0, duration: exitDuration.seconds)

    /// How long `exit` runs. Wait this long for a departure to finish before the next step.
    package static let exitDuration: Duration = .milliseconds(300)

    /// How far a walkthrough page slides in from as it arrives going forward.
    package static let pageSlide: CGFloat = 32

    /// How far a row or chip travels into place as it enters, such as a walkthrough row filling in.
    package static let entranceOffset: CGFloat = 10

    /// How far a piece flies in from beside its card, such as a walkthrough link row arriving
    /// from the trailing edge. Far enough that it starts outside a phone's column.
    package static let flyInDistance: CGFloat = 320

    /// How far a tile rises from below its card as it flies in.
    package static let flyInRise: CGFloat = 260

    /// How far a control rises from below its place as it enters, such as a walkthrough player's
    /// speed, pitch, and loop controls.
    package static let controlRise: CGFloat = 40

    /// How far a rising tile drifts sideways toward its corner of origin.
    package static let flyInDrift: CGFloat = 130

    /// How far a rising tile is turned, in degrees, until it settles flat.
    package static let flyInTilt: Double = 10

    /// The gap between one staggered item's entrance and the next.
    package static let stagger: Duration = .milliseconds(80)

    /// How long the walkthrough's welcome screen shows, from its first frame until it starts to
    /// fade into the first page: time for its entrance to settle, then a pause to read it.
    package static let welcomeShowing: Duration = .seconds(2)

    /// The welcome screen's cross-fade into the walkthrough's first page.
    package static let welcomeFade: Animation = .easeInOut(duration: 0.5)

    /// How many times an attention pulse repeats before it stops on its own.
    package static let pulseRepeats = 3

    /// How long a screen waits after it appears for its navigation transition to settle, before
    /// it shows a tip, starts its empty state's entrance, or pulses a control.
    package static let navigationSettleDelay: Duration = .milliseconds(600)

    /// One half of a placeholder row's repeating pulse, from faint to brighter or back. It
    /// repeats while the empty screen that holds it is on view.
    package static let placeholderPulse: Animation = .easeInOut(duration: 1.2)

    /// One swing of a playing level bar, from low to high or back. Each bar runs at its own
    /// pace, so the bars never move as one.
    package static func levelBarSwing(_ index: Int) -> Animation {
        .easeInOut(duration: 0.6 / (1 + Double(index) * 0.35))
    }

    /// A placeholder row's opacity at the faint end of its pulse, and at rest under Reduce Motion.
    package static let placeholderFaint: Double = 0.35

    /// A placeholder row's opacity at the bright end of its pulse.
    package static let placeholderBright: Double = 0.7

    /// How many images one pulse of the record tab's dot runs through. A tab bar item takes an
    /// image, not a view, so its pulse is a run of images.
    package static let recordTabPulseFrameCount = 36

    /// How far the record tab's dot fades at the middle of a pulse, as a share of full opacity.
    package static let recordTabPulseFade: Double = 0.6

    /// How long a list takes to make room for a row it adds or close up after one it removes,
    /// with the system's own animation.
    package static let listRowChange: Duration = .milliseconds(350)

    /// How often a drawn live waveform adds a bar, such as the walkthrough's recorder.
    package static let liveLevelInterval: Duration = .milliseconds(110)

    /// How long a drawn playhead takes to cross its waveform at full speed, such as the
    /// walkthrough's player. Shorter than the recording it stands for, so the movement reads.
    package static let illustrationSweep: Duration = .seconds(7)

    /// How wide a loop's bracket starts, as a share of its full width, before it grows into place.
    package static let loopBracketStartScale: CGFloat = 0.2

    /// How far a control shrinks as it presses itself in an illustration.
    package static let illustrationPressScale: CGFloat = 0.9

    /// How far a map is zoomed in before it settles to rest.
    package static let mapSettleScale: CGFloat = 1.18

    /// A map moving to another area, slow enough to follow where it goes.
    package static let mapMove: Animation = .easeInOut(duration: 0.5)

    /// A map pin dropping onto its place, overshooting a little before it rests.
    package static let pinDrop: Animation = .spring(duration: 0.6, bounce: 0.35)

    /// How far above its place a map pin starts its drop.
    package static let pinDropHeight: CGFloat = 40

    /// How long one spreading ring takes, such as under a map pin or around a control a tip names.
    package static let ringPulseDuration: Duration = .milliseconds(1200)

    /// One pulse of the ring under a map pin, spreading as it fades. Repeat it `pulseRepeats` times.
    package static let ringPulse: Animation = .easeOut(duration: ringPulseDuration.seconds)

    /// How far a control's attention ring spreads past its edge before it fades out.
    package static let pulseSpread: CGFloat = 10

    /// The line width of a control's attention ring.
    package static let pulseRingWidth: CGFloat = 2

    /// How long a tip waits after it appears before it demonstrates a swipe.
    package static let swipeHintDelay: Duration = .milliseconds(800)

    /// How long a demonstrated swipe holds its actions in view before the row slides back.
    package static let swipeHintHold: Duration = .milliseconds(600)

    /// How far a pin's ring spreads, as a multiple of its size at rest.
    package static let ringPulseScale: CGFloat = 2.4

    /// A pin's ring as each pulse begins: its size, as a share of its drawn size, and its opacity.
    package static let ringRestScale: CGFloat = 0.3
    package static let ringRestOpacity: Double = 0.6

    /// A control's attention ring's opacity as each pulse begins.
    package static let attentionRingOpacity: Double = 0.45

    /// A number that counts as it changes, such as a running timer's digits.
    package static let digitChange: Animation = .snappy

    /// How small a check mark's disc starts before it springs to full size.
    package static let checkDiscStartScale: CGFloat = 0.5

    /// The entrance for the item at `index` in a staggered group, delayed by `stagger` per
    /// position. Use it so a group arrives in order. Reduce Motion gets `reducedFade` for every
    /// item, with no delay.
    package static func staggered(_ index: Int, reduceMotion: Bool) -> Animation? {
        reduceMotion ? reducedFade : staggeredEntrance(index)
    }

    /// The entrance for the item at `index` in a staggered group, delayed by `stagger` per
    /// position, for a caller that handles Reduce Motion itself.
    package static func staggeredEntrance(_ index: Int) -> Animation {
        entrance.delay(staggerDelay(index).seconds)
    }

    /// How long the item at `index` in a staggered group waits before it starts, for a motion
    /// other than the entrance that still runs in the group's order.
    package static func staggerDelay(_ index: Int) -> Duration {
        stagger * index
    }

    /// A screen's state change: ``MacMotion/state`` on the Mac and `phone` elsewhere, or none
    /// under Reduce Motion.
    package static func stateChange(phone: Animation, reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        #if os(macOS)
            return MacMotion.state
        #else
            return phone
        #endif
    }

    /// A fade over `duration`, for a mark whose timing its caller sets, such as a row's highlight.
    package static func fade(over duration: Duration) -> Animation {
        .easeInOut(duration: duration.seconds)
    }
}

extension View {
    /// The library's press: dims to `opacity` while pressed, over `Motion.press`.
    package func pressDim(_ isPressed: Bool, to opacity: Double = ControlMetrics.pressedOpacity) -> some View {
        self.opacity(isPressed ? opacity : 1).animation(Motion.press, value: isPressed)
    }

    /// Shakes sideways each time `failures` changes. Reduce Motion leaves the view still.
    package func failureShake(_ failures: Int) -> some View {
        modifier(FailureShake(failures: failures))
    }

    /// Shrinks to `scale` the moment a press starts and springs back on release. Reduce Motion
    /// leaves the view still.
    package func pressScale(_ isPressed: Bool, to scale: CGFloat) -> some View {
        modifier(PressScale(isPressed: isPressed, scale: scale))
    }
}

private struct PressScale: ViewModifier {
    let isPressed: Bool
    let scale: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(isPressed && !reduceMotion ? scale : 1)
            .animation(isPressed ? nil : Motion.spring, value: isPressed)
    }
}

private struct FailureShake: ViewModifier {
    let failures: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let offsets = reduceMotion ? [] : Motion.shakeOffsets
        let step = Motion.shakeDuration.seconds / Double(max(offsets.count, 1))
        content.keyframeAnimator(initialValue: CGFloat.zero, trigger: failures) { view, offset in
            view.offset(x: offset)
        } keyframes: { _ in
            KeyframeTrack {
                for offset in offsets { CubicKeyframe(offset, duration: step) }
            }
        }
    }
}
