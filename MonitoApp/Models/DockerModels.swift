import Foundation

public struct DockerContainerInfo: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var image: String
    public var status: String
    public var state: String // running / exited / paused
    public var ports: String
    public var cpuPercent: Double
    public var memoryText: String
    public var createdAt: String
    public var composeProject: String?

    public var isRunning: Bool {
        state.lowercased() == "running" || status.lowercased().hasPrefix("up")
    }
}

public struct DockerImageInfo: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var repository: String
    public var tag: String
    public var size: String
    public var createdSince: String

    public var fullName: String {
        tag.isEmpty || tag == "<none>" ? repository : "\(repository):\(tag)"
    }
}

public struct DockerVolumeInfo: Identifiable, Hashable, Codable, Sendable {
    public var id: String { name }
    public var name: String
    public var driver: String
    public var mountpoint: String
}

public struct DockerNetworkInfo: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var driver: String
    public var scope: String
}

public struct DockerComposeProject: Identifiable, Hashable, Codable, Sendable {
    public var id: String { name }
    public var name: String
    public var status: String
    public var configFiles: String
}

public struct DockerOverview: Hashable, Codable, Sendable {
    public var daemonVersion: String
    public var containers: [DockerContainerInfo]
    public var images: [DockerImageInfo]
    public var volumes: [DockerVolumeInfo]
    public var networks: [DockerNetworkInfo]
    public var composeProjects: [DockerComposeProject]
    public var isServiceRunning: Bool
}

public enum DockerContainerAction: String, Sendable {
    case start
    case stop
    case restart
    case remove
}
