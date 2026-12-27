import Foundation
import OTransCore
import OTransMLX

private struct PageInput: Codable {
    let reader: String
    let page: Int
    let rows: [Dialogue]
}

private struct Result: Encodable {
    let reader: String
    let page, round: Int
    let seconds: Double
    let text: [String]
    let resident, footprint: UInt64
}

// Sample the benchmark itself and, for Ollama, an isolated server and its
// workers. Use the same counters for both engines. The two counters overlap.
private final class Sampler {
    let server: Int32?
    private let queue = DispatchQueue(label: "OTrans.memory")
    private let timer: DispatchSourceTimer
    private var peak: (UInt64, UInt64) = (0, 0)

    init(server: Int32?) {
        self.server = server
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.setEventHandler { [weak self] in self?.sample() }
        timer.schedule(deadline: .now(), repeating: .milliseconds(50))

        timer.resume()
    }

    deinit { timer.cancel() }

    func sample() {
        var ids = [getpid()]
        if let server {
            ids.append(server)
            var children = [Int32](repeating: 0, count: 32)
            let count = proc_listchildpids(server, &children, 128)
            if count > 0 { ids += children.prefix(Int(count)).filter { $0 > 0 } }
        }
        var rss: UInt64 = 0
        var footprint: UInt64 = 0
        for pid in Set(ids) {
            var info = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            if status == 0 {
                rss += info.ri_resident_size
                footprint += info.ri_phys_footprint
            }
        }
        peak = (max(peak.0, rss), max(peak.1, footprint))
    }

    func readAndReset() -> (UInt64, UInt64) {
        queue.sync {
            sample()
            defer { peak = (0, 0) }
            return peak
        }
    }
}

@main struct HyBenchmark {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count >= 3, ["mlx", "ollama"].contains(args[1]),
              let rounds = Int(args[2]), (1...10).contains(rounds)
        else {
            print("HyBenchmark mlx|ollama rounds [localURL] [serverPID] < pages.json")
            return
        }
        let native = args[1] == "mlx"
        let pages = try JSONDecoder().decode([PageInput].self, from: FileHandle.standardInput.readDataToEndOfFile())
        let server = args.count > 4 ? Int32(args[4]) : nil
        let sampler = Sampler(server: native ? nil : server)
        let url = args.count > 3 ? args[3] : "http://127.0.0.1:11434"
        let ollama = native ? nil : try Ollama(settings: LocalModel(address: url, model: ModelPreset.hyMT.rawValue))
        for round in 1...rounds {
            var names = [String: ReadingNames]()
            for page in pages {
                // Hold the glossary constant across engines. Never feed either
                // engine's previous predictions into the other's prompt.
                names[page.reader, default: ReadingNames()].observe(page.rows.map(\.text))
                let context = names[page.reader]!
                _ = sampler.readAndReset()
                let start = ProcessInfo.processInfo.systemUptime
                let translated: [Dialogue]
                if let ollama {
                    translated = try await ollama.translate(page.rows, names: context)
                } else {
                    translated = try await HyMLX.shared.translate(page.rows, names: context)
                }
                let seconds = ProcessInfo.processInfo.systemUptime - start
                let (rss, footprint) = sampler.readAndReset()
                precondition(translated.map(\.box) == page.rows.map(\.box))
                let result = Result(reader: page.reader, page: page.page, round: round, seconds: seconds,
                                    text: translated.map(\.text), resident: rss, footprint: footprint)
                print(String(decoding: try JSONEncoder().encode(result), as: UTF8.self))
                fflush(stdout)
            }
        }
    }
}
