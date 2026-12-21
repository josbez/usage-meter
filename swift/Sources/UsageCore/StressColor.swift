import Foundation

// The stress ramp: green → orange → red as a limit fills up.
// One implementation for the widget, notifications, the menu bar ring and the
// notch; dev/dashboard.html carries the same algorithm between its
// `stress-ramp:begin/end` markers (StressRampParityTests runs both and compares).
//
// The two halves blend in HSL, not RGB: a straight RGB blend from green to
// orange loses saturation half-way and turns olive (taak 87).

public typealias RGB = (r: Int, g: Int, b: Int)

/// --stress-low / --stress-mid / --stress-high in dev/dashboard.html
public let stressStops: [RGB] = [(52, 199, 89), (255, 149, 0), (255, 59, 48)]

struct HSL { var h: Double; var s: Double; var l: Double }

func rgbToHSL(_ c: RGB) -> HSL {
    let r = Double(c.r) / 255, g = Double(c.g) / 255, b = Double(c.b) / 255
    let mx = max(r, g, b), mn = min(r, g, b)
    let l = (mx + mn) / 2
    if mx == mn { return HSL(h: 0, s: 0, l: l) }
    let d = mx - mn
    let s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
    var h: Double
    if mx == r { h = (g - b) / d + (g < b ? 6 : 0) }
    else if mx == g { h = (b - r) / d + 2 }
    else { h = (r - g) / d + 4 }
    return HSL(h: h * 60, s: s, l: l)
}

/// floor(x + 0.5): the same rounding as JS Math.round.
@inline(__always) func jsRound(_ x: Double) -> Int { Int((x + 0.5).rounded(.down)) }

func hslToRGB(_ c: HSL) -> RGB {
    let ch = (1 - abs(2 * c.l - 1)) * c.s
    let hp = c.h / 60
    let x = ch * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
    let (r1, g1, b1): (Double, Double, Double)
    switch hp {
    case ..<1: (r1, g1, b1) = (ch, x, 0)
    case ..<2: (r1, g1, b1) = (x, ch, 0)
    case ..<3: (r1, g1, b1) = (0, ch, x)
    case ..<4: (r1, g1, b1) = (0, x, ch)
    case ..<5: (r1, g1, b1) = (x, 0, ch)
    default:   (r1, g1, b1) = (ch, 0, x)
    }
    let m = c.l - ch / 2
    return (jsRound((r1 + m) * 255), jsRound((g1 + m) * 255), jsRound((b1 + m) * 255))
}

/// Stress colour for `pct` (clamped to 0…100; fractions allowed).
public func stressColor(_ pct: Double) -> RGB {
    let p = max(0, min(100, pct))
    let (a, b, t) = p <= 50
        ? (stressStops[0], stressStops[1], p / 50)
        : (stressStops[1], stressStops[2], (p - 50) / 50)
    let x = rgbToHSL(a), y = rgbToHSL(b)
    var dh = y.h - x.h
    if dh > 180 { dh -= 360 } else if dh < -180 { dh += 360 }
    var h = x.h + dh * t
    if h < 0 { h += 360 } else if h >= 360 { h -= 360 }
    return hslToRGB(HSL(h: h, s: x.s + (y.s - x.s) * t, l: x.l + (y.l - x.l) * t))
}

public func stressColor(_ pct: Int) -> RGB { stressColor(Double(pct)) }
