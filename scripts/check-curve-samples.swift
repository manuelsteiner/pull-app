import Foundation

// The samples line under a curve (CurveSamples), for shots and brews alike.
// swiftc -parse-as-library Native/CurveSamples.swift scripts/check-curve-samples.swift -o /tmp/check-curve-samples
@main
struct CheckCurveSamples {
    static func main() {
        let none = CurveSamples(received: 292, total: 292)
        precondition(none.count == "292 of 292 samples" && none.lost == nil, "none missing: the total still shows")
        let few = CurveSamples(received: 1964, total: 1966)
        precondition(few.count == "1964 of 1966 samples" && few.lost == nil, "under 5 %: no loss shown")
        let five = CurveSamples(received: 190, total: 200)
        precondition(five.count == "190 of 200 samples" && five.lost == nil, "exactly 5 %: no loss shown")
        let over = CurveSamples(received: 1327, total: 1400)
        precondition(over.count == "1327 of 1400 samples" && over.lost == "73 lost over Bluetooth", "over 5 %")
        precondition(CurveSamples(received: 1893, total: 1966).lost == nil, "73 of 1966 is 3.7 %: no loss shown")
        precondition(CurveSamples(received: 189, total: 200).lost == "11 lost over Bluetooth", "just over 5 %")
        let bare = CurveSamples(received: 292, total: nil)
        precondition(bare.count == "292 samples" && bare.lost == nil, "no total")
        let below = CurveSamples(received: 292, total: 280)
        precondition(below.count == "292 samples" && below.lost == nil, "a total below the count")
        precondition(CurveSamples(received: 0, total: 0).count == "0 of 0 samples")
        for text in [none.count, few.count, over.count, over.lost ?? "", bare.count] {
            precondition(!text.contains("readings") && !text.contains("Partial"), text)
        }
        print("check-curve-samples: ok")
    }
}
