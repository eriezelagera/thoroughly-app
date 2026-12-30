import Darwin

/// Keep earlier checks valid while later siblings are inspected. Watch only the already
/// approved descriptors, never a parent subtree. The nonblocking poll commits the observation.
final class GuidanceWatch {
    private let limit: Int
    let queue = kqueue()
    private let ceiling = sysconf(_SC_OPEN_MAX) - 64
    private var held = [Int32]()

    init(limit: Int) throws {
        self.limit = limit
        guard queue >= 0, fcntl(queue, F_SETFD, FD_CLOEXEC) == 0 else { throw Gap.unavailable }
    }

    func add(_ fd: Int32, allowMembershipChanges: Bool = false) throws {
        guard held.count < limit, fd < ceiling else { throw Gap.budget }
        let copy = fcntl(fd, F_DUPFD_CLOEXEC, 0)
        guard copy >= 0 else { throw Gap.budget }
        held.append(copy)
        // Early membership churn can be rechecked. Binding or access changes always veto a pass.
        var flags = NOTE_DELETE | NOTE_ATTRIB | NOTE_RENAME | NOTE_REVOKE
        if !allowMembershipChanges { flags |= NOTE_WRITE | NOTE_EXTEND | NOTE_LINK }
        var event = kevent64_s(ident: UInt64(copy), filter: Int16(EVFILT_VNODE), flags: UInt16(EV_ADD),
                               fflags: UInt32(flags), data: 0, udata: 0, ext: (0, 0))
        guard kevent64(queue, &event, 1, nil, 0, 0, nil) == 0 else { throw Gap.unavailable }
    }

    func requireStable() throws { try Self.poll(queue) }

    static func poll(_ queue: Int32) throws {
        var event = kevent64_s(), timeout = timespec()
        guard kevent64(queue, nil, 0, &event, 1, 0, &timeout) == 0 else { throw Check.changed }
    }

    deinit {
        if queue >= 0 { close(queue) }
        for fd in held { close(fd) }
    }
}
