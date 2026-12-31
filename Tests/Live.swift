import Foundation

@main struct LiveCheck {
    static func main() async {
        let results = await withTaskGroup(of: (Provider, Result<Reading, UsageError>).self) { group in
            for provider in Provider.allCases {
                group.addTask { (provider, Clients.read(provider)) }
            }
            var success = true
            for await (provider, result) in group {
                switch result {
                case .success(let reading):
                    print(provider.rawValue, reading.percent(), "left,", countdown(until: reading.reset, from: Date()),
                          "until", reading.reset.formatted(), "checked", age(of: reading.asOf, at: Date()))
                case .failure(let error):
                    print(provider.rawValue, error.rawValue)
                    success = false
                }
            }
            return success
        }
        if !results { exit(1) }
    }
}
