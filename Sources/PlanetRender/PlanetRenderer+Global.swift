import Foundation
import Metal
import PlanetCore
import PlanetGen
import simd

/// Global-layer fields for one planet, computed on the coarse cube grid.
public struct GlobalFields: Sendable {
    /// The coarse cube grid all per-cell arrays are laid out on.
    public let grid: CubeGrid
    /// Raw global heights (before erosion).
    public let rawHeights: [Float]
    /// Eroded heights.
    public let heights: [Float]
    /// Sea level in the same units as `heights`.
    public let seaLevel: Float
    /// Flow directions and accumulation from the erosion pass.
    public let hydrology: Hydrology
    /// Annual temperature and precipitation per cell.
    public let climate: Climate
    /// Biome per cell.
    public let biomes: [Biome]
    /// River strength 0...1 per cell (0 = no river).
    public let river: [Float]
    /// Lake surface height per cell, or -1e9 where there is no lake.
    public let lake: [Float]
    /// Extra moisture from nearby rivers and lakes (0...~0.75).
    public let wetness: [Float]
    /// Civilisation: rural density, cities and roads (empty without population).
    public let settlements: Settlements
    /// Magma ocean of a solid protoplanet (F:N, #105): melt share per cell,
    /// 0 = cooled crust, 1 = open melt, from the same pattern the shaders draw
    /// (and the summary emission map shows). Empty for every other body.
    /// On such worlds `climate.temperature` is the melt temperature, rain is 0
    /// and `biomes` are `.magma` / `.lavaCrust`.
    public let melt: [Float]
    /// km per height unit (terrain relief scale used by the simulation).
    public var kmPerUnit: Float = 10
    /// Wall time the simulation took.
    public let seconds: Double
}

extension PlanetRenderer {
    /// Samples the global terrain (no fractal detail) on a cube grid, erodes it,
    /// and derives drainage, climate and biomes. `n` = cells per face edge.
    public func computeGlobalFields(n: Int = 192) -> GlobalFields {
        Self.simulate(globalInputs(n: n))
    }

    /// Everything the CPU simulation needs; sampled on the GPU (fast).
    struct GlobalInputs: Sendable {
        let grid: CubeGrid
        let raw: [Float]
        let sea: Float
        let kmPerUnit: Float
        let climate: Climate.Parameters
        let atmosphere: Float
        let vegetation: Float
        let population: Float
        let seed: UInt64
        /// Melt share per cell for a solid protoplanet (F:N); empty otherwise.
        let melt: [Float]
        let t0: Date
    }

    func globalInputs(n: Int) -> GlobalInputs {
        // Raw global heights: field disabled so the sample is the uneroded terrain.
        var p = baseParams()
        p.fieldN = 0
        return Self.globalInputs(spec: spec, n: n, waterLevel: waterLevel, ctx: gpu, plates: platesBuffer,
                                 field: fieldBuffer, params: p)
    }

    nonisolated static func globalInputs(spec: PlanetSpec, n: Int, waterLevel: Float, ctx: GPUContext,
                                         plates: MTLBuffer, field: MTLBuffer, params: GPUPlanetParams) -> GlobalInputs {
        let t0 = Date()
        let grid = CubeGrid(n: n)
        let dirs = (0..<grid.cellCount).map { SIMD3<Float>(grid.direction($0)) }
        var raw: [Float] = []
        raw.reserveCapacity(dirs.count)
        let batch = 65_536
        for start in stride(from: 0, to: dirs.count, by: batch) {
            raw += PlanetCompute.terrainHeights(at: Array(dirs[start..<min(start + batch, dirs.count)]), octaves: 0,
                                                ctx: ctx, plates: plates, field: field, params: params)
        }
        // Magma ocean (#105): the same pattern the shaders draw, per cell.
        var melt: [Float] = []
        if params.proto == 1 && spec.fab.kind == .solid {
            melt.reserveCapacity(dirs.count)
            for start in stride(from: 0, to: dirs.count, by: batch) {
                melt += PlanetCompute.melt(at: Array(dirs[start..<min(start + batch, dirs.count)]),
                                           ctx: ctx, plates: plates, field: field, params: params)
            }
        }
        let mountainScale = Self.mountainScale(spec)
        let hasOcean = waterLevel > -1
        var cp = Climate.Parameters()
        cp.axialTiltDeg = spec.axialTiltDeg
        cp.kmPerUnit = mountainScale * Float(spec.radiusKm)
        cp.meanTemperature = Self.meanTemperature(spec)
        // Denser air carries more water (and warms; see meanTemperature).
        cp.humidity = hasOcean ? min(1.4, spec.atmosphereDensity.squareRoot()) : 0
        cp.recycling = 0.25 + 0.5 * (spec.fab.kind == .solid ? min(spec.vegetation * 1.5, 1) : 0)
        if !hasOcean { cp.datum = raw.sorted()[raw.count / 2] }
        cp.seed = spec.seed &* 0x9E3779B97F4A7C15
        return GlobalInputs(grid: grid, raw: raw, sea: waterLevel, kmPerUnit: cp.kmPerUnit, climate: cp,
                            atmosphere: spec.atmosphereDensity,
                            vegetation: spec.fab.kind == .solid ? spec.vegetation : 0,
                            population: spec.fab.kind == .solid && spec.atmosphereDensity > 0.05 ? spec.population : 0,
                            seed: spec.seed, melt: melt, t0: t0)
    }

    /// CPU part: erosion, drainage, climate, biomes. Pure, safe off the main actor.
    nonisolated static func simulate(_ i: GlobalInputs) -> GlobalFields {
        let grid = i.grid, raw = i.raw, sea = i.sea, cp = i.climate
        let nb = grid.neighbours()
        let hasOcean = sea > -1
        let oceanSea = hasOcean ? sea : (raw.min() ?? 0) - 1
        var heights = raw
        if hasOcean && i.atmosphere > 0.05 {
            // Climate on raw terrain drives erosion; final climate uses the eroded surface.
            let c0 = Climate.compute(grid: grid, heights: raw, seaLevel: sea, neighbours: nb, parameters: cp)
            var ep = Erosion.Parameters()
            ep.passes = 5
            heights = Erosion.run(heights: raw, seaLevel: sea, grid: grid, neighbours: nb,
                                  rain: c0.rain.map { 0.2 + $0 }, parameters: ep).heights
        }
        var climate = Climate.compute(grid: grid, heights: heights, seaLevel: oceanSea, neighbours: nb, parameters: cp)
        // Magma ocean (#105): formation heat sets the surface temperature, and
        // no rain falls on rock at hundreds of degrees.
        let molten = i.melt.count == grid.cellCount
        if molten {
            climate = Climate(temperature: i.melt.map(Biome.moltenTemperature(melt:)),
                              rain: [Float](repeating: 0, count: grid.cellCount))
        }
        // Routing surface: the smooth global height plus correlated roughness
        // a few cells across. Real terrain is rough at every scale, which is
        // what makes drainage dendritic; without it flow runs in parallel lines.
        let routing = heights
        let hy = Hydrology.compute(heights: routing, seaLevel: oceanSea, neighbours: nb, rain: climate.rain.map { 0.1 + $0 })
        // Rivers start at a fixed catchment area (≈ 4 cells at n = 192), not a
        // share of the planet, so finer grids add tributaries. Strength is
        // log-scaled from a thin thread (0.05) to a main stem (1) across ~3
        // decades of catchment area, so trees show many thin branches.
        let riverStart = Float(grid.cellCount) / 221_184 * 4
        var river = [Float](repeating: 0, count: grid.cellCount)
        // Lakes: depressions filled deeper than a threshold become standing water
        // (rendered as water at the spill level). Rivers inside a lake are not
        // drawn; the flow re-emerges at the outlet, so no rings or dead ends.
        let lakeDepth: Float = 0.004
        var lake = [Float](repeating: -1e9, count: grid.cellCount)
        if hasOcean {
            for c in 0..<grid.cellCount where heights[c] > sea && hy.filled[c] - heights[c] > lakeDepth {
                lake[c] = hy.filled[c]
            }
        }
        if hasOcean {
            for c in 0..<grid.cellCount where heights[c] > sea && hy.accumulation[c] > riverStart
                && lake[c] < -1e8 {
                river[c] = min(1, 0.04 + log10(hy.accumulation[c] / riverStart) / 3.4)
            }
            // Lake outlets: the lake cell that spills into dry land carries the
            // river segment out to the rim, so the outflow is connected.
            for c in 0..<grid.cellCount where lake[c] > -1e8 && hy.accumulation[c] > riverStart {
                let d = Int(hy.downstream[c])
                if d >= 0 && lake[d] < -1e8 {
                    river[c] = min(1, 0.04 + log10(hy.accumulation[c] / riverStart) / 3.4)
                }
            }
        }
        // Wetness: rivers and lakes water the land around them (floodplains,
        // groundwater, irrigation-like oases). Spread a few cells and fed into
        // the rain used by the biome classification, so arid land along a river
        // turns fertile.
        var wet = [Float](repeating: 0, count: grid.cellCount)
        if hasOcean {
            for c in 0..<grid.cellCount where heights[c] > sea {
                wet[c] = lake[c] > -1e8 ? 0.6 : (river[c] > 0 ? 0.25 + 0.5 * river[c] : 0)
            }
            for _ in 0..<3 {
                let src = wet
                for c in 0..<grid.cellCount {
                    var m: Float = src[c]
                    for k in 0..<8 { m = max(m, src[Int(nb[c * 8 + k])] * 0.6) }
                    wet[c] = m
                }
            }
        }
        let biomes = (0..<grid.cellCount).map { c in
            molten ? Biome.classifyMolten(melt: i.melt[c]) :
            Biome.classify(ocean: hasOcean && heights[c] <= sea, temperature: climate.temperature[c],
                           rain: min(1, climate.rain[c] + wet[c]), km: max(0, (heights[c] - (cp.datum ?? sea)) * i.kmPerUnit),
                           vegetation: i.vegetation, hasWater: hasOcean)
        }
        var sp = Settlements.Parameters()
        sp.population = i.population
        sp.seed = i.seed &* 0xD1B54A32D192ED03
        sp.kmPerUnit = i.kmPerUnit
        let settlements = Settlements.compute(grid: grid, heights: heights, seaLevel: sea, neighbours: nb,
                                              temperature: climate.temperature, rain: (0..<grid.cellCount).map { min(1, climate.rain[$0] + wet[$0]) },
                                              river: river, lake: lake, parameters: sp)
        return GlobalFields(grid: grid, rawHeights: raw, heights: heights, seaLevel: sea, hydrology: hy,
                            climate: climate, biomes: biomes, river: river, lake: lake, wetness: wet,
                            settlements: settlements, melt: i.melt, kmPerUnit: i.kmPerUnit, seconds: Date().timeIntervalSince(i.t0))
    }

    /// Urban share per cell, from the settlement simulation's terrain-aware
    /// city growth (`Settlements.urban`).
    nonisolated static func urbanField(_ f: GlobalFields) -> [Float] {
        let u = f.settlements.urban
        return u.count == f.grid.cellCount ? u : [Float](repeating: 0, count: f.grid.cellCount)
    }

    /// Road bit mask per cell: bit k set when a road runs to neighbour k.
    nonisolated static func roadMasks(_ f: GlobalFields) -> [UInt32] {
        var m = [UInt32](repeating: 0, count: f.grid.cellCount)
        guard !f.settlements.roads.isEmpty else { return m }
        let nb = f.grid.neighbours()
        for (a, b) in f.settlements.roads {
            for k in 0..<8 where Int(nb[a * 8 + k]) == b { m[a] |= 1 << k; break }
        }
        return m
    }

    /// Land heights plus smoothed per-cell random relief (ocean untouched).
    nonisolated static func roughen(_ h: [Float], sea: Float, grid: CubeGrid, neighbours nb: [Int32], seed: UInt64) -> [Float] {
        let n = h.count
        var r = (0..<n).map { c -> Float in
            var z = UInt64(c) &* 0x9E3779B97F4A7C15 ^ seed
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return Float((z ^ (z >> 31)) >> 40) / Float(1 << 24) - 0.5
        }
        // A few blur passes give relief correlated over ~3 cells.
        for _ in 0..<3 {
            let src = r
            for c in 0..<n {
                var s = src[c] * 2
                for k in 0..<8 { s += src[Int(nb[c * 8 + k])] }
                r[c] = s / 10
            }
        }
        let landRange = max((h.max() ?? 1) - sea, 0.01)
        let amp = landRange * 0.06
        return (0..<n).map { c in h[c] > sea ? h[c] + r[c] * amp * 4 : h[c] }
    }

    /// Rough global mean surface temperature (°C) from the star and atmosphere.
    var meanTemperature: Float { Self.meanTemperature(spec) }

    nonisolated static func meanTemperature(_ spec: PlanetSpec) -> Float {
        // Earth-calibrated: 5778 K star → 15 °C; thicker air warms (greenhouse).
        let star = (spec.starTemperatureK / 5778 - 1) * 60
        // Stellar flux: equilibrium temperature scales with flux^¼ (288 K at Earth).
        let flux = 288 * (pow(max(spec.insolation, 1e-4), 0.25) - 1)
        let greenhouse = (min(spec.atmosphereDensity, 3) - 1) * 12
        return 15 + star + flux + greenhouse - (1 - min(spec.atmosphereDensity, 1)) * 30
    }

    /// Packs the fields into the GPU buffer read by `sampleField` (64 bytes per cell).
    func uploadGlobalFields(_ f: GlobalFields) {
        guard let buf = Self.packFields(f, spec: spec, device: device) else { return }
        fieldBuffer = buf
        fieldN = Int32(f.grid.n)
        globalFields = f
    }

    nonisolated static func packFields(_ f: GlobalFields, spec: PlanetSpec, device: MTLDevice) -> MTLBuffer? {
        let count = f.grid.cellCount
        let landVegetation = spec.fab.kind == .solid ? spec.vegetation : 0
        guard let buf = device.makeBuffer(length: count * 64, options: .storageModeShared) else { return nil }
        let urban = Self.urbanField(f)
        let roadMask = Self.roadMasks(f)
        let centres = Self.cityCentres(f)
        let p = buf.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        for c in 0..<count {
            // Ocean cells carry the land biome their climate would give: fractal
            // detail lifts some vertices above sea level, and they must not get
            // ocean albedo (dark band) or blend it into the coast.
            var b = f.biomes[c]
            if b == .ocean || b == .seaIce {
                b = Biome.classify(ocean: false, temperature: f.climate.temperature[c], rain: min(1, f.climate.rain[c] + f.wetness[c]),
                                   km: 0, vegetation: landVegetation, hasWater: f.seaLevel > -1)
            }
            // Rain as seen by the biomes includes river/lake wetness.
            p[c * 4] = SIMD4(f.heights[c] - f.rawHeights[c], f.climate.temperature[c],
                             min(1, f.climate.rain[c] + f.wetness[c]), f.river[c])
            // b: x = downstream cell index (exact in Float below 2^24, -1 = none),
            // y = river strength there, w = eroded cell height. Biome colour is
            // classified per vertex, so it is not stored.
            _ = b
            let d = Int(f.hydrology.downstream[c])
            p[c * 4 + 1] = SIMD4(Float(d), d >= 0 ? f.river[d] : 0, f.lake[c], f.heights[c])
            p[c * 4 + 2] = SIMD4(f.settlements.density[c], urban[c], Float(roadMask[c]), 0)
            p[c * 4 + 3] = centres[c]
        }
        return buf
    }

    /// City-centre marker per cell: the exact centre direction of the largest
    /// city whose centre lies in the cell, and its size (negative = coastal);
    /// zero elsewhere. The patch shader measures km to it for downtown and
    /// waterfront districts.
    @_spi(Diagnostics) public nonisolated static func cityCentres(_ f: GlobalFields) -> [SIMD4<Float>] {
        var out = [SIMD4<Float>](repeating: .zero, count: f.grid.cellCount)
        for city in f.settlements.cities where city.size > 0.01 && out[city.cell].w == 0 {
            out[city.cell] = SIMD4(SIMD3<Float>(city.direction), Float(city.size) * (city.coastal ? -1 : 1))
        }
        return out
    }
}
