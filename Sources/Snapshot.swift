import AppKit
import MetalKit

/// Draws one frame of a scene to a PNG file without opening a window. Handy when writing a scene.
///
///     LiveWallpaper --snapshot aurora 40 1440x932 aurora.png
func runSnapshot(_ arguments: [String]) -> Int32 {
    let size = arguments.count == 4 ? arguments[2].split(separator: "x").compactMap { Int($0) } : []
    guard size.count == 2, size.allSatisfy({ (1...8192).contains($0) }),
          let scene = Scene(rawValue: arguments[0]), let time = Double(arguments[1]) else {
        let names = Scene.allCases.map(\.rawValue).joined(separator: "|")
        print("usage: LiveWallpaper --snapshot <\(names)> <seconds> <width>x<height> <file.png>")
        return 2
    }
    do {
        let milliseconds = try snapshot(scene, time: time, width: size[0], height: size[1],
                                        to: URL(fileURLWithPath: arguments[3]))
        print(String(format: "%@: %.2f ms of GPU time", arguments[3], milliseconds))
        return 0
    } catch {
        print("error: \(error.localizedDescription)")
        return 1
    }
}

private func snapshot(_ scene: Scene, time: Double, width: Int, height: Int, to url: URL) throws -> Double {
    let renderer = try SceneRenderer()
    try renderer.prepare(scene)

    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: SceneRenderer.pixelFormat, width: width, height: height, mipmapped: false)
    descriptor.usage = .renderTarget
    descriptor.storageMode = .shared
    guard let texture = renderer.device.makeTexture(descriptor: descriptor) else {
        throw WallpaperError("Couldn't set up the graphics processor.")
    }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].loadAction = .dontCare
    pass.colorAttachments[0].storeAction = .store

    // Draw the same frame many times and keep the best time, because an idle GPU starts out slow.
    var best = Double.infinity
    for _ in 0..<60 {
        guard let buffer = renderer.queue.makeCommandBuffer() else {
            throw WallpaperError("Couldn't set up the graphics processor.")
        }
        renderer.draw(scene, time: time, size: CGSize(width: width, height: height), pass: pass, in: buffer)
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }
        best = min(best, buffer.gpuEndTime - buffer.gpuStartTime)
    }

    let rowBytes = width * 4
    var pixels = Data(count: rowBytes * height)
    pixels.withUnsafeMutableBytes {
        texture.getBytes($0.baseAddress!, bytesPerRow: rowBytes,
                         from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    }
    let layout = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
    guard let provider = CGDataProvider(data: pixels as CFData),
          let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                              bytesPerRow: rowBytes, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGBitmapInfo(rawValue: layout), provider: provider, decode: nil,
                              shouldInterpolate: false, intent: .defaultIntent),
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw WallpaperError("Couldn't make the PNG.")
    }
    try png.write(to: url)
    return best * 1000
}
