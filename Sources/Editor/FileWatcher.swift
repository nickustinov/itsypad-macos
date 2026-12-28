import Foundation

final class FileWatcher {
    private var sources: [URL: DispatchSourceFileSystemObject] = [:]
    private var fileDescriptors: [URL: Int32] = [:]
    private var debounceWork: [URL: DispatchWorkItem] = [:]

    func watch(url: URL, callback: @escaping () -> Void) {
        stop(url: url)

        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .revoke],
            queue: .main
        )

        source.setEventHandler { [weak self] in
            // An atomic save replaces the file. Ignore any event queued on the
            // old descriptor before we switched to the newly written one.
            guard let self, self.fileDescriptors[url] == fd else { return }
            self.scheduleChange(url: url, delay: 0.2, callback: callback)
        }

        source.setCancelHandler {
            close(fd)
        }

        fileDescriptors[url] = fd
        sources[url] = source
        source.resume()
    }

    private func scheduleChange(url: URL, delay: TimeInterval, callback: @escaping () -> Void) {
        debounceWork[url]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // A replacement may take seconds to arrive. Back off while the
            // path is absent, retaining a cancellable watch until tab close.
            if !FileManager.default.fileExists(atPath: url.path) {
                self.scheduleChange(url: url, delay: min(delay * 2, 15), callback: callback)
            } else {
                self.debounceWork.removeValue(forKey: url)
                callback()
            }
        }
        debounceWork[url] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func stop(url: URL) {
        debounceWork[url]?.cancel()
        debounceWork.removeValue(forKey: url)
        sources[url]?.cancel()
        sources.removeValue(forKey: url)
        fileDescriptors.removeValue(forKey: url)
    }

    func stopAll() {
        for url in sources.keys {
            stop(url: url)
        }
    }
}
