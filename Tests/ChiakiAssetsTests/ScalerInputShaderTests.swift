import ChiakiAssets
import Foundation
import Metal
import Testing

private struct ScalerColourConfig {
    var tenBit: UInt32 = 0
    var fullRange: UInt32 = 0
    var bt2020: UInt32 = 0
    var perceptualQuantiser: UInt32 = 0
    var toneMap: UInt32 = 0
    var diagnosticMode: UInt32 = 0
    var referenceWhiteNits: Float = 203
    var adjust: UInt32 = 1
    var brightness: Float = 0
    var contrast: Float = 1.05
    var saturation: Float = 1
    var gamma: Float = 1
    var deband: UInt32 = 0
    var frame: UInt32 = 0
    var headroom: Float = 1
    var contentPeak: Float = 1
    var markerX: Float = -1
    var markerY: Float = 0
}

/// Runs the kernel that feeds the spatial scaler over a black limited-range 8-bit frame.
private func scalerInput(_ config: ScalerColourConfig, device: MTLDevice) throws -> [Float] {
    let width = 16, height = 16
    let shaderURL = try #require(ChiakiAssets.url(forResource: "VideoColour", withExtension: "txt"))
    let library = try device.makeLibrary(source: String(contentsOf: shaderURL, encoding: .utf8), options: nil)
    let pipeline = try device.makeComputePipelineState(
        function: try #require(library.makeFunction(name: "colour_planes_native"))
    )
    let luma = try #require(device.makeTexture(descriptor: .texture2DDescriptor(
        pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false
    )))
    let chroma = try #require(device.makeTexture(descriptor: .texture2DDescriptor(
        pixelFormat: .rg8Unorm, width: width / 2, height: height / 2, mipmapped: false
    )))
    let black = [UInt8](repeating: 16, count: width * height)
    let neutral = [UInt8](repeating: 128, count: width * height / 2)
    luma.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: black, bytesPerRow: width)
    chroma.replace(
        region: MTLRegionMake2D(0, 0, width / 2, height / 2), mipmapLevel: 0, withBytes: neutral, bytesPerRow: width
    )
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false
    )
    descriptor.usage = .shaderWrite
    descriptor.storageMode = .shared
    let output = try #require(device.makeTexture(descriptor: descriptor))
    var config = config
    let command = try #require(device.makeCommandQueue()?.makeCommandBuffer())
    let encoder = try #require(command.makeComputeCommandEncoder())
    encoder.setComputePipelineState(pipeline)
    encoder.setBytes(&config, length: MemoryLayout<ScalerColourConfig>.size, index: 0)
    encoder.setTexture(luma, index: 0)
    encoder.setTexture(chroma, index: 1)
    encoder.setTexture(output, index: 2)
    encoder.dispatchThreads(
        MTLSize(width: width, height: height, depth: 1),
        threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
    )
    encoder.endEncoding()
    command.commit()
    command.waitUntilCompleted()
    var pixels = [Float16](repeating: 0, count: width * height * 4)
    output.getBytes(
        &pixels, bytesPerRow: width * 8, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0
    )
    return pixels.map(Float.init)
}

@Test func adjustedSDRBlacksStayAtZeroForTheSpatialScaler() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    var config = ScalerColourConfig()
    #expect(try scalerInput(config, device: device).allSatisfy { $0 >= 0 })
    config.contrast = 1
    config.brightness = -0.01
    #expect(try scalerInput(config, device: device).allSatisfy { $0 >= 0 })
}
