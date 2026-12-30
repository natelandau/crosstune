import CrosstuneDesign
import SwiftUI
import Testing

struct PhoneMotionTests {
    @Test func reduceMotionCrossFadesInsteadOfMoving() {
        let motion = PhoneMotion.resolve(reduceMotion: true, animatesPhoneMotion: true)
        #expect(motion == .crossFade)
        #expect(motion.animation(.spring()) != nil)
        #expect(motion.animation(.spring(), reduced: nil) == nil)
        #expect(motion.countTransition(value: 2) == .opacity)
    }

    @Test func reduceMotionFadesAStaggeredEntrance() {
        #expect(Motion.staggered(0, reduceMotion: true) == Motion.reducedFade)
    }
}
