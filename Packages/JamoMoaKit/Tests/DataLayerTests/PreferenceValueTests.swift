@testable import DataLayer
import Foundation
import Testing

/// Settings values keep their kind through a property list — a Boolean stays a
/// Boolean, a whole number stays whole.
struct PreferenceValueTests {
    @Test func booleansAndNumbersStayApart() {
        #expect(PreferenceValue(propertyList: NSNumber(value: true)) == .bool(true))
        #expect(PreferenceValue(propertyList: NSNumber(value: 1)) == .int(1))
        #expect(PreferenceValue(propertyList: NSNumber(value: 1.5)) == .double(1.5))
        #expect(PreferenceValue(propertyList: true as Any) == .bool(true))
    }

    @Test func aPropertyListRoundTrips() throws {
        let value = PreferenceValue.dictionary([
            "list": .array([.string("a"), .int(2), .bool(false)]),
            "when": .date(Date(timeIntervalSince1970: 0)),
            "bytes": .data(Data([0, 1])),
        ])
        let data = try PropertyListSerialization.data(fromPropertyList: value.propertyList, format: .xml, options: 0)
        let back = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        #expect(PreferenceValue(propertyList: back) == value)
    }

    @Test func somethingElseIsNoValue() {
        #expect(PreferenceValue(propertyList: NSObject()) == nil)
        #expect(PreferenceValue(propertyList: [NSObject()]) == nil)
    }
}
