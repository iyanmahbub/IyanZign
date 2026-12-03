//
//  IZSRPInteger.swift
//  IyanZignCore
//
//  The small arbitrary-precision integer the password proof needs. Apple's
//  SRP group is 2048 bits, and the platform does not expose a big-integer type,
//  so this file implements only the operations the exchange uses: conversion,
//  comparison, full multiplication, addition, and modular arithmetic.
//

import Foundation

/// Unsigned big-endian integer stored as little-endian 32-bit limbs.
struct IZSRPInteger: Equatable, Sendable {
    private var limbs: [UInt32]

    init(_ value: UInt32 = 0) {
        limbs = value == 0 ? [] : [value]
    }

    init(data: Data) {
        var values: [UInt32] = []
        var accumulator: UInt32 = 0
        var shift: UInt32 = 0
        for byte in data.reversed() {
            accumulator |= UInt32(byte) << shift
            shift += 8
            if shift == 32 {
                values.append(accumulator)
                accumulator = 0
                shift = 0
            }
        }
        if shift > 0 {
            values.append(accumulator)
        }
        limbs = values
        normalize()
    }

    init(hex: String) {
        var cleaned = hex
        if cleaned.count % 2 == 1 {
            cleaned = "0" + cleaned
        }
        var bytes = Data()
        bytes.reserveCapacity(cleaned.count / 2)
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            let next = cleaned.index(index, offsetBy: 2)
            bytes.append(UInt8(cleaned[index..<next], radix: 16) ?? 0)
            index = next
        }
        self.init(data: bytes)
    }

    var isZero: Bool {
        limbs.isEmpty
    }

    var isOdd: Bool {
        limbs.first.map { $0 & 1 == 1 } ?? false
    }

    var bitWidth: Int {
        guard let top = limbs.last else {
            return 0
        }
        return (limbs.count - 1) * 32 + (UInt32.bitWidth - top.leadingZeroBitCount)
    }

    /// Minimal big-endian bytes, without leading zero octets.
    var data: Data {
        guard !limbs.isEmpty else {
            return Data([0])
        }
        var bytes = Data()
        for limb in limbs.reversed() {
            bytes.append(UInt8((limb >> 24) & 0xFF))
            bytes.append(UInt8((limb >> 16) & 0xFF))
            bytes.append(UInt8((limb >> 8) & 0xFF))
            bytes.append(UInt8(limb & 0xFF))
        }
        while bytes.count > 1, bytes.first == 0 {
            bytes.removeFirst()
        }
        return bytes
    }

    /// Fixed-width big-endian bytes, left padded with zero octets.
    func padded(to length: Int) -> Data {
        let raw = data
        guard raw.count < length else {
            return raw.suffix(length)
        }
        return Data(repeating: 0, count: length - raw.count) + raw
    }

    func bit(at index: Int) -> Bool {
        let limb = index / 32
        guard limb < limbs.count else {
            return false
        }
        return limbs[limb] & (UInt32(1) << UInt32(index % 32)) != 0
    }

    mutating func shiftRightOne() {
        var carry: UInt32 = 0
        for index in limbs.indices.reversed() {
            let next = limbs[index] & 1
            limbs[index] = (limbs[index] >> 1) | (carry << 31)
            carry = next
        }
        normalize()
    }

    /// Difference of two magnitudes.
    ///
    /// Subtraction is exact only when `left >= right`; the precondition keeps a
    /// negative result from silently wrapping into a huge positive value.
    static func - (left: IZSRPInteger, right: IZSRPInteger) -> IZSRPInteger {
        precondition(left >= right)
        var result = [UInt32](repeating: 0, count: left.limbs.count)
        var borrow: Int64 = 0
        for index in left.limbs.indices {
            let difference = Int64(left.limbs[index]) - Int64(right.limb(at: index)) - borrow
            if difference < 0 {
                result[index] = UInt32(bitPattern: Int32(truncatingIfNeeded: difference + (Int64(1) << 32)))
                borrow = 1
            } else {
                result[index] = UInt32(difference)
                borrow = 0
            }
        }
        var value = IZSRPInteger()
        value.limbs = result
        value.normalize()
        return value
    }

    /// Compound subtraction, defined so `-=` is available where it reads better.
    static func -= (left: inout IZSRPInteger, right: IZSRPInteger) {
        left = left - right
    }

    static func + (left: IZSRPInteger, right: IZSRPInteger) -> IZSRPInteger {
        let count = max(left.limbs.count, right.limbs.count)
        var result = [UInt32](repeating: 0, count: count + 1)
        var carry: UInt64 = 0
        for index in 0..<count {
            let sum = UInt64(left.limb(at: index)) + UInt64(right.limb(at: index)) + carry
            result[index] = UInt32(sum & 0xFFFF_FFFF)
            carry = sum >> 32
        }
        result[count] = UInt32(carry)
        var value = IZSRPInteger()
        value.limbs = result
        value.normalize()
        return value
    }

    static func * (left: IZSRPInteger, right: IZSRPInteger) -> IZSRPInteger {
        guard !left.isZero, !right.isZero else {
            return IZSRPInteger()
        }
        var result = [UInt32](repeating: 0, count: left.limbs.count + right.limbs.count)
        for row in left.limbs.indices {
            var carry: UInt64 = 0
            for column in right.limbs.indices {
                let index = row + column
                let product = UInt64(left.limbs[row]) * UInt64(right.limbs[column])
                    + UInt64(result[index]) + carry
                result[index] = UInt32(product & 0xFFFF_FFFF)
                carry = product >> 32
            }
            result[row + right.limbs.count] = UInt32(carry)
        }
        var value = IZSRPInteger()
        value.limbs = result
        value.normalize()
        return value
    }

    /// Modular multiplication by repeated doubling.
    static func multiplyMod(
        _ left: IZSRPInteger,
        _ right: IZSRPInteger,
        modulus: IZSRPInteger
    ) -> IZSRPInteger {
        guard !modulus.isZero else {
            return IZSRPInteger()
        }
        var result = IZSRPInteger()
        var addend = left.reduced(modulo: modulus)
        var multiplier = right.reduced(modulo: modulus)
        while !multiplier.isZero {
            if multiplier.isOdd {
                result = addMod(result, addend, modulus: modulus)
            }
            addend = addMod(addend, addend, modulus: modulus)
            multiplier.shiftRightOne()
        }
        return result
    }

    /// Modular exponentiation with square-and-multiply.
    static func powerMod(
        base: IZSRPInteger,
        exponent: IZSRPInteger,
        modulus: IZSRPInteger
    ) -> IZSRPInteger {
        guard !modulus.isZero else {
            return IZSRPInteger()
        }
        var result = IZSRPInteger(1).reduced(modulo: modulus)
        var factor = base.reduced(modulo: modulus)
        var power = exponent
        while !power.isZero {
            if power.isOdd {
                result = multiplyMod(result, factor, modulus: modulus)
            }
            factor = multiplyMod(factor, factor, modulus: modulus)
            power.shiftRightOne()
        }
        return result
    }

    func reduced(modulo modulus: IZSRPInteger) -> IZSRPInteger {
        precondition(!modulus.isZero)
        guard self >= modulus else {
            return self
        }
        var remainder = self
        while remainder >= modulus {
            remainder -= modulus
        }
        return remainder
    }

    static func subtractMod(
        _ left: IZSRPInteger,
        _ right: IZSRPInteger,
        modulus: IZSRPInteger
    ) -> IZSRPInteger {
        let a = left.reduced(modulo: modulus)
        let b = right.reduced(modulo: modulus)
        if a >= b {
            return a - b
        }
        return modulus - (b - a)
    }

    private static func addMod(
        _ left: IZSRPInteger,
        _ right: IZSRPInteger,
        modulus: IZSRPInteger
    ) -> IZSRPInteger {
        let sum = left + right
        guard sum >= modulus else {
            return sum
        }
        return sum - modulus
    }

    static func < (left: IZSRPInteger, right: IZSRPInteger) -> Bool {
        if left.limbs.count != right.limbs.count {
            return left.limbs.count < right.limbs.count
        }
        for index in left.limbs.indices.reversed() where left.limbs[index] != right.limbs[index] {
            return left.limbs[index] < right.limbs[index]
        }
        return false
    }

    private func limb(at index: Int) -> UInt32 {
        index < limbs.count ? limbs[index] : 0
    }

    private mutating func normalize() {
        while limbs.last == 0 {
            limbs.removeLast()
        }
    }
}

extension IZSRPInteger: Comparable {}
