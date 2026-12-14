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
                    pulled: Int? = nil, created: Int = 0, freeze: String = "null") -> WebBean {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let roast = roasted.map { "\"\(iso(-$0))\"" } ?? "null"
        let rest = window.map { "[\($0[0]), \($0[1])]" } ?? "null"
        let json = """
        {"id": "\(name)", "name": "\(name)", "roast_date": \(roast), "rest_days": \(rest), "shots": \(shots),
         "last_pulled_at": \(pulled.map(String.init) ?? "null"), "created_at": \(created), "freeze": \(freeze)}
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
        // New bags by ready day (in-window ready 2 days ago, cookie in 3,
        // choco in 5, forever in 19), undated last; then opened ones.
        precondition(names(order) == ["in-window", "cookie", "choco", "forever", "undated-old", "undated-new",
                                      "open-ready", "open-late", "open-undated"], "\(names(order))")
        // Start: the bag pulled last.
        precondition(order[WebBean.carouselStart(order)].name == "open-ready")
        // Nothing pulled: the first ready new bag, else the first.
        let fresh = WebBean.carousel(beans.filter { $0.lastPulledAt == nil })
        precondition(fresh[WebBean.carouselStart(fresh)].name == "in-window")
        let resting = WebBean.carousel([bag("a", roasted: 1), bag("b", roasted: 2)])
        precondition(resting[WebBean.carouselStart(resting)].name == "b")
        // Freezer days push the ready day on.
        let thawed = bag("thawed", roasted: 10, freeze: "{\"from\": \"\(iso(-10))\", \"until\": \"\(iso(-4))\"}")
        precondition(thawed.daysToReady == 3, "\(String(describing: thawed.daysToReady))")
        print("carousel order ok")
    }
}
