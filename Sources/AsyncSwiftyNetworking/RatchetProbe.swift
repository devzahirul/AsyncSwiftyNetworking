// Temporary probe for #69: a non-Sendable capture in an @Sendable closure. Reverted before merge.
final class RatchetProbeBox {
    var value = 0
}

func ratchetProbe() -> @Sendable () -> Int { // coverage:ignore: temporary ratchet probe
    let box = RatchetProbeBox() // coverage:ignore: temporary ratchet probe
    return { box.value } // coverage:ignore: temporary ratchet probe
}
