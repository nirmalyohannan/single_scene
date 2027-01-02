import Foundation

/// What scene_bridge reports, one JSON object per line.
struct Status: Decodable, Equatable {
    var port: Int
    var devices: [Device]
    var jobs: [Job]
    var tools: [Tool]
    var history: [Job]
    var limits: [String: Limits]
    var addresses: [String]

    /// Contains the secret that lets a phone connect.
    var pairing: String

    /// How other AI apps start the bridge as an MCP server.
    var command: [String]
}

struct Device: Decodable, Equatable, Identifiable {
    var id: String
    var name: String
    var seen: Date
    var connected: Bool
}

/// A request that runs, or a finished one.
struct Job: Decodable, Equatable {
    var id: String?
    var provider: String
    var label: String
    var model: String?
    var effort: String?
    var project: String?
    var device: String
    var started: Date
    var steps: Int
    var step: String?

    var seconds: Int?
    /// "stopped" or "failed"; nothing if it went well.
    var ended: String?
    var read: Int?
    var written: Int?

    var ai: String {
        [label, model, effort.map(effortLabel)].compactMap { $0 }.joined(separator: " · ")
    }

    /// The step in the user's words.
    var doing: String {
        switch step {
        case nil: "Thinking"
        case "get_project": "Reading the project"
        case "contact_sheet", "view_frames": "Looking at the footage"
        case "get_transcript": "Listening to the speech"
        case "open_attachment": "Opening your files"
        case "sound_effect_add": "Adding a sound effect"
        case "search_youtube": "Searching YouTube"
        case "add_from_youtube": "Fetching from YouTube"
        case "list_playlists": "Looking through your playlists"
        case "save_to_playlist": "Saving to a playlist"
        case "search_web_photos": "Searching photos on the web"
        case "add_web_photo": "Fetching a photo"
        case "find_beats", "find_silences", "match_loudness": "Listening to the sound"
        case "captions_add": "Making captions"
        case "measure_colours": "Measuring the colours"
        case "export_video": "Exporting the video"
        case "smart_models": "Getting a smart tool"
        case "undo_my_edits": "Undoing"
        default: "Editing"
        }
    }
}

struct Tool: Decodable, Equatable, Identifiable {
    var id: String
    var label: String
    var installed: Bool
    var ready: Bool
    var problem: String?
    var models: [Model]

    struct Model: Decodable, Equatable {
        var label: String
    }
}

struct Limits: Decodable, Equatable {
    var read: Date
    var windows: [Window]

    struct Window: Decodable, Equatable {
        var label: String
        var used: Double
        var resets: Date?

        /// What was read is no longer true once the plan's window began anew.
        func isOver(at now: Date) -> Bool { resets.map { $0 < now } ?? false }
    }
}

enum Report: Equatable {
    case status(Status)
    case failed(inUse: Bool, message: String)

    init(line: String) throws {
        struct Kind: Decodable {
            var t: String
            var inUse: Bool?
            var message: String?
        }
        let data = Data(line.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            // Dart writes three or six digits after the second.
            let whole = text.replacing(/\.\d+/, with: "")
            guard let date = try? Date(whole, strategy: .iso8601) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: text))
            }
            return date
        }
        let kind = try decoder.decode(Kind.self, from: data)
        if kind.t == "error" {
            self = .failed(inUse: kind.inUse ?? false, message: kind.message ?? "")
        } else {
            self = .status(try decoder.decode(Status.self, from: data))
        }
    }
}

func effortLabel(_ effort: String) -> String {
    switch effort {
    case "xhigh": "Very high"
    case "max": "Highest"
    default: effort.capitalized
    }
}

/// What one AI did over some days.
struct Usage: Equatable, Identifiable {
    var id: String { label }
    var label: String
    var jobs = 0
    var seconds = 0
    var read = 0
    var written = 0

    static func of(_ history: [Job], since: Date) -> [Usage] {
        var found: [String: Usage] = [:]
        for job in history where job.started >= since {
            var usage = found[job.provider] ?? Usage(label: job.label)
            usage.jobs += 1
            // Desktop apps stay open for long without working.
            if job.provider != "desktop" { usage.seconds += job.seconds ?? 0 }
            usage.read += job.read ?? 0
            usage.written += job.written ?? 0
            found[job.provider] = usage
        }
        return found.values.sorted { $0.jobs != $1.jobs ? $0.jobs > $1.jobs : $0.label < $1.label }
    }
}
