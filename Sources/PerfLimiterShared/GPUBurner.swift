// GPUBurner.swift — a short full-GPU load used to calibrate "100 %" GPU power.
import Foundation
import Metal

public final class GPUBurner: @unchecked Sendable {
    private var running = false
    private let lock = NSLock()
    public init() {}

    public func start() {
        lock.lock(); running = true; lock.unlock()
        Thread { [self] in
            guard let dev = MTLCreateSystemDefaultDevice() else { return }
            let src = """
            #include <metal_stdlib>
            using namespace metal;
            kernel void mm(device const float *A [[buffer(0)]], device const float *B [[buffer(1)]],
                           device float *C [[buffer(2)]], constant uint &N [[buffer(3)]],
                           uint2 g [[thread_position_in_grid]], uint2 l [[thread_position_in_threadgroup]]) {
              uint r = g.y, c = g.x;
              threadgroup float As[16][16], Bs[16][16];
              float a = 0;
              for (uint t = 0; t < N / 16; t++) {
                As[l.y][l.x] = A[r * N + t * 16 + l.x];
                Bs[l.y][l.x] = B[(t * 16 + l.y) * N + c];
                threadgroup_barrier(mem_flags::mem_threadgroup);
                for (uint i = 0; i < 16; i++) a = fma(As[l.y][i], Bs[i][l.x], a);
                threadgroup_barrier(mem_flags::mem_threadgroup);
              }
              C[r * N + c] = a;
            }
            """
            guard let lib = try? dev.makeLibrary(source: src, options: nil), let fn = lib.makeFunction(name: "mm"),
                  let pso = try? dev.makeComputePipelineState(function: fn), let q = dev.makeCommandQueue() else { return }
            var n: UInt32 = 2048
            let bytes = Int(n) * Int(n) * 4
            guard let A = dev.makeBuffer(length: bytes), let B = dev.makeBuffer(length: bytes),
                  let C = dev.makeBuffer(length: bytes) else { return }
            while self.isRunning {
                guard let cb = q.makeCommandBuffer() else { break }
                for _ in 0..<4 {
                    guard let e = cb.makeComputeCommandEncoder() else { break }
                    e.setComputePipelineState(pso)
                    e.setBuffer(A, offset: 0, index: 0); e.setBuffer(B, offset: 0, index: 1); e.setBuffer(C, offset: 0, index: 2)
                    e.setBytes(&n, length: 4, index: 3)
                    e.dispatchThreads(MTLSize(width: Int(n), height: Int(n), depth: 1),
                                      threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
                    e.endEncoding()
                }
                cb.commit(); cb.waitUntilCompleted()
            }
        }.start()
    }
    public func stop() { lock.lock(); running = false; lock.unlock() }
    private var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }
}
