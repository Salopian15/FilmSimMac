import Foundation
import Metal
import MetalPerformanceShaders
import CoreImage

public enum EngineError: LocalizedError {
    case noMetal, shader(String), texture
    public var errorDescription: String? {
        switch self {
        case .noMetal: "This Mac has no Metal device."
        case .shader(let s): "Shader compile failed: \(s)"
        case .texture: "Could not allocate GPU memory for this image."
        }
    }
}

/// The developed frame plus the intermediate state the microscope needs.
public final class DevelopedFrame: @unchecked Sendable {
    public let image: CIImage                 // linear sRGB (extended), origin at 0,0
    public let film: CompiledFilm
    public let size: CGSize
    let exposure: MTLTexture
    let halo: MTLTexture
    let params: DevelopParams
    let lutBuffer: MTLBuffer
    let specBuffer: MTLBuffer
    /// Size of the frame on film, in microns.
    public let frameMicrons: CGSize

    init(image: CIImage, film: CompiledFilm, size: CGSize, exposure: MTLTexture, halo: MTLTexture,
         params: DevelopParams, lutBuffer: MTLBuffer, specBuffer: MTLBuffer) {
        self.image = image; self.film = film; self.size = size; self.exposure = exposure; self.halo = halo
        self.params = params; self.lutBuffer = lutBuffer; self.specBuffer = specBuffer
        frameMicrons = CGSize(width: size.width * film.pixelPitch, height: size.height * film.pixelPitch)
    }
}

public final class FilmEngine: @unchecked Sendable {
    public let device: MTLDevice
    public let ciContext: CIContext
    let queue: MTLCommandQueue
    let toLayers, grainNoise, developDyes, scanFilm, microscope: MTLComputePipelineState
    let upsampleTextures: [MTLTexture]
    public static let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    /// The scene enters the film in linear Rec.2020 so wide-gamut colours aren't clipped.
    public static let sceneSpace = CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020)!

    public init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw EngineError.noMetal }
        self.device = device
        self.queue = queue
        let lib: MTLLibrary
        do { lib = try device.makeLibrary(source: filmShaderSource, options: nil) } catch { throw EngineError.shader("\(error)") }
        func pipe(_ name: String) throws -> MTLComputePipelineState {
            guard let f = lib.makeFunction(name: name) else { throw EngineError.shader("missing \(name)") }
            return try device.makeComputePipelineState(function: f)
        }
        toLayers = try pipe("toLayers")
        grainNoise = try pipe("grainNoise")
        developDyes = try pipe("developDyes")
        scanFilm = try pipe("scanFilm")
        microscope = try pipe("microscope")
        ciContext = CIContext(mtlDevice: device, options: [
            .workingColorSpace: Self.linear,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false,
        ])

        // Spectral upsampling coefficient cubes (one per dominant channel).
        let up = SpectralUpsampler.shared
        let res = SpectralUpsampler.res
        var cubes: [MTLTexture] = []
        for face in 0..<3 {
            let d = MTLTextureDescriptor()
            d.textureType = .type3D
            d.pixelFormat = .rgba32Float
            d.width = res; d.height = res; d.depth = res
            d.usage = [.shaderRead]
            guard let t = device.makeTexture(descriptor: d) else { throw EngineError.texture }
            up.coefficients[face].withUnsafeBytes { raw in
                t.replace(region: MTLRegionMake3D(0, 0, 0, res, res, res), mipmapLevel: 0, slice: 0,
                          withBytes: raw.baseAddress!, bytesPerRow: res * 16, bytesPerImage: res * res * 16)
            }
            cubes.append(t)
        }
        upsampleTextures = cubes
    }

    func texture(_ w: Int, _ h: Int, _ fmt: MTLPixelFormat = .rgba16Float) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: max(1, w), height: max(1, h), mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite, .renderTarget]
        d.storageMode = .private
        guard let t = device.makeTexture(descriptor: d) else { throw EngineError.texture }
        return t
    }

    func dispatch(_ enc: MTLComputeCommandEncoder, _ pso: MTLComputePipelineState, _ w: Int, _ h: Int) {
        enc.setComputePipelineState(pso)
        enc.dispatchThreads(MTLSize(width: w, height: h, depth: 1),
                            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
    }

    func blur(_ cb: MTLCommandBuffer, _ src: MTLTexture, _ dst: MTLTexture, sigma: Double) {
        let b = MPSImageGaussianBlur(device: device, sigma: Float(sigma))
        b.edgeMode = .clamp
        b.encode(commandBuffer: cb, sourceTexture: src, destinationTexture: dst)
    }

    /// Develops a scene-linear image. `grainOrigin` is the pixel offset of this image inside
    /// the full frame, so crops get identical grain to the full render at the same scale.
    public func develop(scene: CIImage, film: CompiledFilm, grainOrigin: SIMD2<UInt32> = .zero) throws -> DevelopedFrame {
        let ext = scene.extent.integral
        let w = Int(ext.width), h = Int(ext.height)
        // Metal textures are top-left origin; Core Image is bottom-left. Flip on the way in.
        let src = scene.transformed(by: CGAffineTransform(translationX: -ext.minX, y: -ext.minY))
            .transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -CGFloat(h)))

        // Five full-size textures, reused as the pipeline moves on:
        //   A: input  → (after toLayers) optical blur 2 → dye blur
        //   B: layer exposure (kept for the microscope)
        //   C: optical blur 1 → final image
        //   D: dye amounts
        //   E: grain noise
        let texA = try texture(w, h), texB = try texture(w, h), texC = try texture(w, h)
        let texD = try texture(w, h), texE = try texture(w, h)

        guard let cb = queue.makeCommandBuffer() else { throw EngineError.noMetal }
        ciContext.render(src, to: texA, commandBuffer: cb, bounds: CGRect(x: 0, y: 0, width: w, height: h), colorSpace: Self.sceneSpace)

        let specData = film.spectralData, lutData = film.lutData, paperData = film.paperLutData
        guard let specBuf = device.makeBuffer(bytes: specData, length: specData.count * 16),
              let lutBuf = device.makeBuffer(bytes: lutData, length: lutData.count * 16),
              let paperBuf = device.makeBuffer(bytes: paperData, length: paperData.count * 16) else { throw EngineError.texture }

        // 1. Scene RGB -> spectrum -> layer exposures; grain field
        var lp = film.layerParams
        var seed = SIMD4<UInt32>(film.settings.grainSeed, grainOrigin.x, grainOrigin.y, 0)
        if let enc = cb.makeComputeCommandEncoder() {
            enc.setTexture(texA, index: 0); enc.setTexture(texB, index: 1)
            for (i, t) in upsampleTextures.enumerated() { enc.setTexture(t, index: 2 + i) }
            enc.setBytes(&lp, length: MemoryLayout<LayerParams>.stride, index: 0)
            enc.setBuffer(specBuf, offset: 0, index: 1)
            dispatch(enc, toLayers, w, h)
            enc.setTexture(texE, index: 0)
            enc.setBytes(&seed, length: MemoryLayout<SIMD4<UInt32>>.stride, index: 0)
            dispatch(enc, grainNoise, w, h)
            enc.endEncoding()
        }

        // 2. Optical MTF: weighted pair of Gaussian blurs of the exposure (published MTF fit)
        let useMTF = film.settings.mtf && max(film.mtfSigma1Px, film.mtfSigma2Px) > 0.3
        var b1 = texB, b2 = texB
        if useMTF {
            if film.mtfSigma1Px > 0.3 { blur(cb, texB, texC, sigma: film.mtfSigma1Px); b1 = texC }
            blur(cb, texB, texA, sigma: max(film.mtfSigma2Px, 0.31)); b2 = texA
        }

        // 3. Halation: red exposure blurred over the base-reflection radius, at reduced resolution
        let useHalo = film.halationStrength > 0 && film.halationSigmaPx > 0.5
        var halo = try texture(1, 1)
        if useHalo {
            let ds = max(1, Int(film.halationSigmaPx / 4))
            let sw = max(1, w / ds), sh = max(1, h / ds)
            let small = try texture(sw, sh)
            halo = try texture(sw, sh)
            MPSImageBilinearScale(device: device).encode(commandBuffer: cb, sourceTexture: texB, destinationTexture: small)
            blur(cb, small, halo, sigma: film.halationSigmaPx / Double(ds))
        }

        // 4. Develop: exposure -> dye amounts
        let useAdj = (film.adjacencyStrength.max() ?? 0) > 0 && film.adjacencySigmaPx > 0.3
        var params = film.developParams(mtf: useMTF, adjacency: useAdj, halation: useHalo)
        if let enc = cb.makeComputeCommandEncoder() {
            enc.setTexture(texB, index: 0); enc.setTexture(b1, index: 1); enc.setTexture(b2, index: 2)
            enc.setTexture(halo, index: 3); enc.setTexture(texD, index: 4)
            enc.setBytes(&params, length: MemoryLayout<DevelopParams>.stride, index: 0)
            enc.setBuffer(lutBuf, offset: 0, index: 1)
            dispatch(enc, developDyes, w, h)
            enc.endEncoding()
        }

        // 5. Adjacency: blurred dye image (development inhibition reach)
        if useAdj { blur(cb, texD, texA, sigma: film.adjacencySigmaPx) }

        // 6. Grain correlation when dye clouds are larger than a pixel
        var grainTex = texE
        var noiseScale: Float = 1
        let grainBlurTex: MTLTexture? = film.grainSigmaPx > 0.5 ? try texture(w, h) : nil
        if let g = grainBlurTex {
            blur(cb, texE, g, sigma: film.grainSigmaPx)
            grainTex = g
            noiseScale = Float(1 / Self.gaussianSumOfSquares(film.grainSigmaPx))
        }

        // 7. Adjacency + grain + spectral scan
        var ns = SIMD4<Float>(noiseScale, 0, 0, 0)
        if let enc = cb.makeComputeCommandEncoder() {
            enc.setTexture(texD, index: 0); enc.setTexture(useAdj ? texA : texD, index: 1)
            enc.setTexture(grainTex, index: 2); enc.setTexture(texC, index: 3)
            enc.setBytes(&params, length: MemoryLayout<DevelopParams>.stride, index: 0)
            enc.setBuffer(specBuf, offset: 0, index: 1)
            enc.setBytes(&ns, length: 16, index: 2)
            enc.setBuffer(paperBuf, offset: 0, index: 3)
            dispatch(enc, scanFilm, w, h)
            enc.endEncoding()
        }
        cb.commit()
        cb.waitUntilCompleted()
        if let e = cb.error { throw EngineError.shader(e.localizedDescription) }

        let img = CIImage(mtlTexture: texC, options: [.colorSpace: Self.linear])!
            .transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -CGFloat(h)))
        return DevelopedFrame(image: img, film: film, size: CGSize(width: w, height: h), exposure: texB, halo: halo,
                              params: params, lutBuffer: lutBuf, specBuffer: specBuf)
    }

    /// Renders `fieldMicrons` of film around `center` (0...1, top-left origin) crystal by crystal.
    public func microscope(_ frame: DevelopedFrame, center: CGPoint, fieldMicrons: Double, size: Int) throws -> CIImage {
        let f = frame.film
        let dst = try texture(size, size)
        var params = frame.params
        var sp = ScopeParams(
            view: .init(Float(center.x), Float(center.y), Float(fieldMicrons), Float(fieldMicrons)),
            frame: .init(Float(frame.frameMicrons.width), Float(frame.frameMicrons.height), 0, 0),
            radius: .init(f.crystalRadius), cell: .init(f.crystalCell), perCell: .init(f.crystalPerCell),
            norm: .init(f.crystalNorm), seed: .init(f.settings.grainSeed, 0, 0, 0))
        guard let cb = queue.makeCommandBuffer(), let enc = cb.makeComputeCommandEncoder() else { throw EngineError.noMetal }
        enc.setTexture(frame.exposure, index: 0); enc.setTexture(frame.halo, index: 1); enc.setTexture(dst, index: 2)
        enc.setBytes(&params, length: MemoryLayout<DevelopParams>.stride, index: 0)
        enc.setBuffer(frame.lutBuffer, offset: 0, index: 1)
        enc.setBuffer(frame.specBuffer, offset: 0, index: 2)
        enc.setBytes(&sp, length: MemoryLayout<ScopeParams>.stride, index: 3)
        dispatch(enc, microscope, size, size)
        enc.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        return CIImage(mtlTexture: dst, options: [.colorSpace: Self.linear])!
            .transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -CGFloat(size)))
    }

    /// Standard deviation of unit white noise after a normalised 2-D Gaussian blur.
    static func gaussianSumOfSquares(_ sigma: Double) -> Double {
        let r = Int(ceil(sigma * 4))
        let w = (-r...r).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
        let s = w.reduce(0, +)
        return w.reduce(0) { $0 + ($1 / s) * ($1 / s) }
    }

    // MARK: Output

    public func cgImage(_ image: CIImage, colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.displayP3)!) -> CGImage? {
        ciContext.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: colorSpace)
    }
}
