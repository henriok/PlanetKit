import simd

/// Annual-mean climate on the global grid. Deliberately simple and explainable:
/// temperature from insolation (latitude, axial tilt) and lapse rate; rain from
/// circulation belts, moisture carried by prevailing winds from the ocean and
/// lost over mountains (rain shadow).
public struct Climate: Sendable {
    /// Mean temperature in °C.
    public let temperature: [Float]
    /// Precipitation, normalised 0...1 (≈ 0...3000 mm/yr).
    public let rain: [Float]

    public init(temperature: [Float], rain: [Float]) {
        self.temperature = temperature
        self.rain = rain
    }
    public struct Parameters: Sendable {
        /// Global mean temperature at sea level, °C (from star and atmosphere).
        public var meanTemperature: Float = 15
        public var axialTiltDeg: Float = 23.4
        /// Height (normalised units) to km above sea level.
        public var kmPerUnit: Float = 10
        /// Moisture of the atmosphere overall (0 = dry world).
        public var humidity: Float = 1
        /// Reference height for the lapse rate on worlds without an ocean
        /// (nil = sea level). Typically the median surface height.
        public var datum: Float? = nil
        /// Share of land rainfall evaporated back into the air (evapotranspiration,
        /// mostly from plants); keeps continental interiors from drying out.
        public var recycling: Float = 0.5
        /// Phase seed for meandering belts.
        public var seed: UInt64 = 0
        public init() {}
    }

    /// Annual-mean insolation relative to the global mean, for a latitude (radians)
    /// and obliquity (radians). Second-order Legendre fit; exact enough for climate bands.
    public static func insolation(latitude: Double, tilt: Double) -> Double {
        let p2 = (3 * sin(latitude) * sin(latitude) - 1) / 2
        let a = -0.625 * (1 - 1.5 * sin(tilt) * sin(tilt))   // 23° → ≈ -0.48
        return max(0, 1 + a * p2)
    }

    public static func compute(grid: CubeGrid, heights: [Float], seaLevel: Float, neighbours: [Int32],
                               parameters p: Parameters) -> Climate {
        let count = heights.count
        let tilt = Double(p.axialTiltDeg) * .pi / 180
        let dirs = (0..<count).map { grid.direction($0) }
        let isOcean = heights.map { $0 <= seaLevel }
        let ref = p.datum ?? seaLevel
        let km = heights.map { max(0, ($0 - ref) * p.kmPerUnit) }

        // Temperature: equator–pole contrast from insolation, 6.5 °C/km lapse rate.
        var temp = [Float](repeating: 0, count: count)
        for c in 0..<count {
            let lat = asin(max(-1, min(1, dirs[c].y)))
            let ins = insolation(latitude: lat, tilt: tilt)
            temp[c] = p.meanTemperature + Float(ins - 1) * 55 - km[c] * 6.5
        }

        // Rain: carry moisture along prevailing winds (easterlies in the tropics,
        // westerlies at mid latitudes, polar easterlies) for a number of steps.
        // Ocean recharges, land rains out a fraction, slopes uphill rain out more.
        var moisture = isOcean.map { $0 ? Float(1) : 0 }
        var rain = [Float](repeating: 0, count: count)
        let steps = max(12, grid.n / 4)
        let stepAngle = 2.0 / Double(grid.n)
        // Upwind cell per cell (static): step against the prevailing wind.
        let upwind: [Int] = (0..<count).map { c in
            let d = dirs[c]
            let east = simd_normalize(simd_cross(SIMD3(0, 1, 0), d) + SIMD3(1e-9, 0, 0))
            let absLat = abs(asin(max(-1, min(1, d.y)))) * 180 / .pi
            let zonal: Double = absLat < 30 ? -1 : (absLat < 60 ? 1 : -1)
            return grid.cell(of: simd_normalize(d - east * zonal * stepAngle))
        }
        for _ in 0..<steps {
            var next = moisture
            for c in 0..<count {
                if isOcean[c] { next[c] = 1; continue }
                let up = upwind[c]
                let carried = moisture[up]
                // Orographic lift: climbing from the upwind cell squeezes out rain.
                let climb = max(0, km[c] - km[up])
                let loss = min(0.9, 0.06 + climb * 0.5)
                let fall = carried * loss
                rain[c] += fall
                // Warm land gives back more; frozen ground almost nothing.
                let warm = max(0, min(1, (temp[c] + 5) / 25))
                next[c] = carried - fall * (1 - p.recycling * warm)
            }
            moisture = next
        }
        // Circulation belts: wet ITCZ and storm tracks, dry subtropics and poles.
        // Belts meander with longitude (planetary waves) so they are not rulers.
        let ph: [Double] = (0..<4).map { (k: Int) -> Double in
            let bits = Double((p.seed >> UInt64(k * 13)) & 1023)
            return bits / 1023 * 2 * Double.pi
        }
        for c in 0..<count {
            let d: SIMD3<Double> = dirs[c]
            let lon: Double = atan2(d.z, d.x)
            // Same terms and order as before, split for the type checker.
            let w1: Double = 7 * sin(2 * lon + ph[0])
            let w2: Double = 4 * sin(5 * lon + ph[1])
            let w3: Double = 3 * sin(3 * lon + d.y * 4 + ph[2])
            let wobble: Double = w1 + w2 + w3
            let latDeg: Double = abs(asin(max(-1, min(1, d.y)))) * 180 / Double.pi
            let side: Double = d.y >= 0 ? 1 : -1
            let absLat: Double = max(0, latDeg + wobble * side * 0.8)
            let itcz = exp(-pow(absLat / 12, 2))
            let subtrop = exp(-pow((absLat - 27) / 9, 2))
            let storm = exp(-pow((absLat - 52) / 12, 2))
            let polar: Double = 0.35 * max(0, (absLat - 65) / 25)
            let beltSum: Double = 0.55 + 0.9 * itcz - 0.5 * subtrop + 0.35 * storm - polar
            let belt = Float(beltSum)
            let local: Float = isOcean[c] ? 0.7 : rain[c] * 0.9
            // Cold air holds less water.
            let cold = max(0.15, min(1, (temp[c] + 25) / 45))
            rain[c] = max(0, min(1, local * max(belt, 0.05) * cold * p.humidity))
        }
        // Smooth a little so grid steps do not show.
        for _ in 0..<2 {
            let src = rain
            for c in 0..<count {
                var s = src[c] * 2
                for k in 0..<8 { s += src[Int(neighbours[c * 8 + k])] }
                rain[c] = s / 10
            }
        }
        return Climate(temperature: temp, rain: rain)
    }
}
