import Foundation
import simd

// Mirrors of the structs in Shaders.swift. SIMD4<Float> has the same size/alignment as float4.

struct LayerParams {
    var gain: SIMD4<Float>
    var counts: SIMD4<UInt32>
    var mc: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var mcLo: SIMD4<Float>
    var mcHi: SIMD4<Float>
}

struct DevelopParams {
    var inter0, inter1, inter2: SIMD4<Float>
    var out0, out1, out2: SIMD4<Float>
    var amin, amax: SIMD4<Float>
    var grainAmp: SIMD4<Float>
    var lut: SIMD4<Float>
    var halation: SIMD4<Float>
    var mtf: SIMD4<Float>
    var adjacency: SIMD4<Float>
    var scanGain: SIMD4<Float>
    var white: SIMD4<Float>
    var counts: SIMD4<UInt32>
    var mode: SIMD4<Float>
    var paperLut: SIMD4<Float>
}

struct ScopeParams {
    var view: SIMD4<Float>
    var frame: SIMD4<Float>
    var radius, cell, perCell, norm: SIMD4<Float>
    var seed: SIMD4<UInt32>
}

extension SIMD4 where Scalar == Float {
    init(_ v: [Double], _ w: Double = 0) {
        self.init(Float(v[0]), Float(v[1]), Float(v[2]), Float(w))
    }
}

extension CompiledFilm {
    var layerParams: LayerParams {
        let c = metamer.coefficients.map { SIMD4<Float>($0) }
        return LayerParams(gain: .init(layerGain), counts: .init(UInt32(Spectral.wavelengths.count), UInt32(SpectralUpsampler.res), 0, 0),
                           mc: (c[0], c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8]),
                           mcLo: .init(metamer.lo), mcHi: .init(metamer.hi))
    }

    func developParams(mtf: Bool, adjacency: Bool, halation: Bool) -> DevelopParams {
        DevelopParams(
            inter0: .init(interlayer.m[0]), inter1: .init(interlayer.m[1]), inter2: .init(interlayer.m[2]),
            out0: .init(outMatrix.m[0]), out1: .init(outMatrix.m[1]), out2: .init(outMatrix.m[2]),
            amin: .init(aMin), amax: .init(aMax),
            grainAmp: .init(grainAmp),
            lut: .init(Float(Self.lutLogMin), Float(Self.lutLogMax), Float(Self.lutSize), 0),
            halation: .init(Float(halationStrength), Float(halationGreen), halation ? 1 : 0, 0),
            mtf: .init(mtfWeight1, mtf ? 1 : 0),
            adjacency: .init(adjacencyStrength, adjacency ? 1 : 0),
            scanGain: .init(scanGain, flare),
            white: .init(whiteXYZ),
            counts: .init(UInt32(Spectral.wavelengths.count), 0, 0, 0),
            mode: .init(isNegative ? 1 : 0, Float(grainMode), isMonochrome ? 1 : 0, 0),
            paperLut: .init(Float(paperLutMin), Float(paperLutMax), Float(Self.lutSize), 0))
    }

    var lutData: [SIMD4<Float>] {
        (0..<Self.lutSize).map { i in SIMD4<Float>(Float(lut[0][i]), Float(lut[1][i]), Float(lut[2][i]), 0) }
    }

    var paperLutData: [SIMD4<Float>] {
        (0..<Self.lutSize).map { i in SIMD4<Float>(Float(paperLut[0][i]), Float(paperLut[1][i]), Float(paperLut[2][i]), 0) }
    }

    /// Per wavelength: film dyes + base, observer, film exposure weights, printer weights, paper dyes.
    var spectralData: [SIMD4<Float>] {
        var out: [SIMD4<Float>] = []
        for k in 0..<Spectral.wavelengths.count {
            out.append(SIMD4<Float>(Float(dyes[0][k]), Float(dyes[1][k]), Float(dyes[2][k]), Float(base[k])))
            out.append(.init(observer[k]))
            out.append(.init(layerWeights[k]))
            out.append(.init(printWeights[k]))
            out.append(SIMD4<Float>(Float(paperDyes[0][k]), Float(paperDyes[1][k]), Float(paperDyes[2][k]), 0))
        }
        return out
    }
}
