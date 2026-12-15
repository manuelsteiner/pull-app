import Foundation

// Compile with Native/WebBean.swift:
// swiftc -parse-as-library Native/WebBean.swift scripts/check-carousel-order.swift -o /tmp/check-carousel-order
@main
struct CheckCarouselOrder {
    static func iso(_ offset: Int) -> String {
        let day = Calendar.current.date(byAdding: .day, value: offset, to: .now)!
        let p = Calendar.current.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
    }

    /// `roasted`: days ago; `window`: rest days; `pulled`: unix s of the last shot.
    static func bag(_ name: String, roasted: Int? = nil, window: [Int]? = [7, 21], shots: Int = 0,
                    pulled: Int? = nil, created: Int = 0, freeze: String = "null", type: String? = nil,
                    brews: Int = 0, brewed: Int? = nil) -> WebBean {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let roast = roasted.map { "\"\(iso(-$0))\"" } ?? "null"
        let rest = window.map { "[\($0[0]), \($0[1])]" } ?? "null"
        let json = """
        {"id": "\(name)", "name": "\(name)", "roast_date": \(roast), "rest_days": \(rest), "shots": \(shots),
         "last_pulled_at": \(pulled.map(String.init) ?? "null"), "created_at": \(created), "freeze": \(freeze),
         "roasting_type": \(type.map { "\"\($0)\"" } ?? "null"), "brews": \(brews),
         "last_brewed_at": \(brewed.map(String.init) ?? "null")}
        """
        return try! decoder.decode(WebBean.self, from: Data(json.utf8))
    }

    static func names(_ beans: [WebBean]) -> [String] { beans.map(\.name) }

    static func main() {
        let beans = [
            bag("undated-new", roasted: nil, created: 30),
            bag("forever", roasted: 2, window: [21, 45]),
            bag("open-late", roasted: 3, shots: 2, pulled: 100),
            bag("choco", roasted: 2),
            bag("cookie", roasted: 4),
            bag("open-ready", roasted: 20, shots: 5, pulled: 300),
            bag("open-undated", roasted: nil, shots: 1, pulled: 200),
            bag("frozen", roasted: 10, freeze: "{\"from\": \"\(iso(-5))\", \"until\": null}"),
            bag("in-window", roasted: 9),
            bag("undated-old", roasted: nil, created: 10),
        ]
        let order = WebBean.carousel(beans)
        // Outward from the middle: new bags to the left, readiest nearest
        // (in-window ready 2 days ago, cookie in 3, choco in 5, forever in
        // 19), undated at the far left; opened ones to the right the same way.
        precondition(names(order) == ["undated-new", "undated-old", "forever", "choco", "cookie", "in-window",
                                      "open-ready", "open-late", "open-undated"], "\(names(order))")
        // Start: the bag pulled last.
        precondition(order[WebBean.carouselStart(order)].name == "open-ready")
        // Nothing pulled: the readiest new bag, next to the middle.
        let fresh = WebBean.carousel(beans.filter { $0.lastPulledAt == nil })
        precondition(fresh[WebBean.carouselStart(fresh)].name == "in-window")
        let resting = WebBean.carousel([bag("a", roasted: 1), bag("b", roasted: 2)])
        precondition(names(resting) == ["a", "b"] && resting[WebBean.carouselStart(resting)].name == "b")
        // Freezer days push the ready day on.
        let thawed = bag("thawed", roasted: 10, freeze: "{\"from\": \"\(iso(-10))\", \"until\": \"\(iso(-4))\"}")
        precondition(thawed.daysToReady == 3, "\(String(describing: thawed.daysToReady))")
        modes()
        print("carousel order ok, Pull and Brew")
    }

    /// Pull shows espresso, omni and untyped bags; Brew filter, omni and
    /// untyped ones. Brew counts "opened" by brews and starts at the bag
    /// brewed last.
    static func modes() {
        let beans = [
            bag("espresso-new", roasted: 9, type: "espresso"),
            bag("espresso-open", roasted: 20, shots: 3, pulled: 500, type: "espresso"),
            bag("filter-new", roasted: 9, type: "filter"),
            bag("filter-open", roasted: 20, type: "filter", brews: 2, brewed: 400),
            bag("omni-both", roasted: 15, shots: 1, pulled: 900, type: "omni", brews: 1, brewed: 100),
            bag("untyped", roasted: 12),
        ]
        let pull = WebBean.carousel(beans, mode: .pull)
        precondition(Set(names(pull)) == ["espresso-new", "espresso-open", "omni-both", "untyped"], "\(names(pull))")
        let brew = WebBean.carousel(beans, mode: .brew)
        precondition(Set(names(brew)) == ["filter-new", "filter-open", "omni-both", "untyped"], "\(names(brew))")
        // Brew: new bags (no brew yet) left of the middle, brewed ones right.
        precondition(names(brew) == ["filter-new", "untyped", "filter-open", "omni-both"], "\(names(brew))")
        // The omni bag was pulled last, but brewed before the filter bag.
        precondition(pull[WebBean.carouselStart(pull, mode: .pull)].name == "omni-both")
        precondition(brew[WebBean.carouselStart(brew, mode: .brew)].name == "filter-open")
        // Nothing brewed yet: the readiest new bag.
        let fresh = WebBean.carousel(beans.filter { $0.lastBrewedAt == nil }, mode: .brew)
        precondition(fresh[WebBean.carouselStart(fresh, mode: .brew)].name == "untyped", "\(names(fresh))")
        precondition(WebBean.lastUsed(beans, mode: .brew).map { beans[$0].name } == "filter-open")
        precondition(WebBean.lastPulled(beans).map { beans[$0].name } == "omni-both")
    }
}
