#!/bin/bash
# Test copy of the core: real files plus Linux stand-ins for Apple-only calls.
R=/home/claude/garlictransfer-ios; D=/home/claude/swift/core
mkdir -p $D/Sources $D/Tests
rsync -a --delete --exclude LinuxStandIns.swift $R/Sources/ $D/Sources/
rsync -a --delete $R/Tests/ $D/Tests/
cat > $D/Package.swift <<'P'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "GarlicCore", products: [.library(name: "GarlicCore", targets: ["GarlicCore"])], dependencies: [.package(path: "../deps/swift-crypto")], targets: [.systemLibrary(name: "CZlib"), .target(name: "GarlicCore", dependencies: ["CZlib", .product(name: "Crypto", package: "swift-crypto")]), .testTarget(name: "GarlicCoreTests", dependencies: ["GarlicCore", .product(name: "Crypto", package: "swift-crypto")])])
P
cat > $D/Sources/GarlicCore/LinuxStandIns.swift <<'S'
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
extension NSLock {
    func withLock<R>(_ body:()throws->R)rethrows->R {lock();defer{unlock()};return try body()}
}
private final class StandInTask:@unchecked Sendable {
    let lock=NSLock();var task:URLSessionTask?;var over=false
    func start(_ t:URLSessionTask) {lock.withLock {task=t;if over {t.cancel()}};t.resume()}
    func cancel() {lock.withLock {over=true;task?.cancel()}}
}
extension URLSession {
    func data(for request:URLRequest)async throws->(Data,URLResponse) {
        let box=StandInTask()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {c in
                box.start(dataTask(with:request){d,r,e in
                    if let d,let r {c.resume(returning:(d,r))} else {c.resume(throwing:e ?? URLError(.unknown))}
                })
            }
        } onCancel: {box.cancel()}
    }
    func data(for request:URLRequest,delegate:URLSessionTaskDelegate?)async throws->(Data,URLResponse) {try await data(for:request)}
    func upload(for request:URLRequest,fromFile file:URL,delegate:URLSessionTaskDelegate?)async throws->(Data,URLResponse) {
        var request=request;request.httpBody=try Data(contentsOf:file)
        return try await data(for:request)
    }
    func data(from url:URL)async throws->(Data,URLResponse) {try await data(for:URLRequest(url:url))}
    func download(for request:URLRequest,delegate:URLSessionTaskDelegate?)async throws->(URL,URLResponse) {
        let (bytes,response)=try await data(for:request)
        let k=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try bytes.write(to:k)
        return (k,response)
    }
}
#endif
S
sed -i 's/^import XCTest$/import XCTest\n@testable import GarlicCore/' $D/Tests/GarlicCoreTests/__none__ 2>/dev/null || true
