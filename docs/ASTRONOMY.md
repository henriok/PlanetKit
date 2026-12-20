# What PlanetKit renders

A tour of the astronomical objects and physical effects in PlanetKit, with
reference renders. Every image below comes straight from the package
(`swift run planet-shots`); nothing is painted or textured by hand.

PlanetKit has four views, each with its own renderer:

| View | Renderer | Scale |
| --- | --- | --- |
| A star and everything around it | `SystemRenderer` | AU, compressed for display |
| One planet or moon, from orbit down to the ground | `PlanetRenderer` | Planet radii, true geometry |
| A star close up | `StarSurfaceRenderer` | Star radii |
| A stellar-mass black hole and its companion | `BlackHoleRenderer` | Schwarzschild radii |

All of them write linear HDR light into one shared post pass (exposure,
bloom, ACES tone map), so brightness and colour are consistent across views.

## Planets and moons

A planet is described by a three-letter **FAB code** (physical type,
atmosphere, biology) and a seed. Everything else, from continents to
cities, is generated procedurally on the GPU, so the same code and seed
give the same world in every app.

| | |
| --- | --- |
| ![Earth-like planet from orbit](images/planet-earthlike.jpg) | ![Ringed gas giant](images/planet-ringed-giant.jpg) |
| Earth-like world (`FAC`): plates, oceans, biomes, clouds and a scattering atmosphere | Cold gas giant (`SFA`) with ringlets, a Cassini-like gap and ring shadows |

**Physical types** cover the whole range from airless rocks to brown dwarfs:
cratered mini worlds (Mercury, the Moon), ice-crust ocean moons (Europa),
frozen dwarfs (Pluto), deserts, Earth-like worlds and ocean worlds in three
size classes up to super-Earths, ice giants, gas giants, super-Jupiters,
hot Jupiters and brown dwarfs. Two **protoplanet** types show young
systems: a solid body with a glowing magma ocean (Earth after the Theia
impact) and a gas giant still swollen and accreting.

**Surfaces**

- Plate tectonics with mountain belts along plate borders, plus fractal
  detail that keeps adding relief down to the pixel.
- Impact craters with a realistic size distribution, fresh ejecta rays and
  worn old basins; flooded basalt maria on airless bodies.
- Io-like volcanism: calderas, lava lakes and plume rings.
- Oceans, lakes and rivers as one water model, with shallow shelves,
  river sediment plumes and seabeds that fade with viewing angle.
- Climate and biomes from latitude, height, axial tilt and insolation;
  polar ice caps; vegetation, deserts and tundra.
- Civilisations: city fabric by day and city lights by night, coloured by
  technology level.

| | | |
| --- | --- | --- |
| ![Mars](images/planet-mars.jpg) | ![Io](images/planet-io.jpg) | ![Titan](images/planet-titan.jpg) |
| Mars | Io: sulphur plains and volcanoes | Titan: thick orange haze |
| ![City lights](images/planet-night-cities.jpg) | ![Magma ocean protoplanet](images/planet-magma-ocean.jpg) | ![Jupiter-like storm](images/planet-giant-storm.jpg) |
| City lights on the night side | Magma-ocean protoplanet | Banded giant with a great storm |

**Atmospheres and sky**

- Single scattering per pixel through air whose density falls off with
  height: Rayleigh blue, a Mie forward glow around the sun and red sunsets
  along the long light path. No textures and no hard edge to the sky.
- Clouds on the same adaptive mesh as the ground, casting shadows.
- Auroral ovals around the poles (green on Earth-like air, violet H₂ aurora
  on giants).
- Toxic and exotic atmospheres (Venus, Titan) tinted by their chemistry.

![Aurora over the night side](images/planet-aurora.jpg)

**From orbit to the ground.** The planet is an adaptive cube-sphere
quadtree, so the camera can fly from a full-disc view down to low flight
over a region. With a `SurfaceCamera` the viewer stands on the ground: the
sky is then computed with physical scale heights and ozone absorption, and
the host's stars, moons and planets are dimmed by the air in front of them.

| | | |
| --- | --- | --- |
| ![A region from low orbit](images/planet-region.jpg) | ![Low flight](images/planet-lowflight.jpg) | ![Sunset from the ground](images/surface-sunset.jpg) |
| Region from low orbit | Low flight | Sunset seen from the ground |

**Rings and moons.** Rings are made of ringlets from a noise spectrum with
a Cassini-like division; the planet shadows the rings and the rings shadow
the planet. A solid protoplanet can carry a broad, clumpy impact debris
ring. Moons and binary pairs (for example Pluto and Charon around their
shared barycentre) follow a full orbit hierarchy.

## Planetary systems

`SystemRenderer` shows a star with its planets, moons, belts and habitable
zone. Orbits are true Keplerian ellipses (a, e, i, Ω, ω) with periods from
Kepler's third law, and planets are lit from the star with its real colour.
Distances are compressed logarithmically and sizes by a square root so a
whole system fits on screen; directions stay true.

`PlanetForge` builds a plausible planetary system for any star from its
mass, temperature and luminosity, and classifies real exoplanets into FAB
codes, so catalogue stars without known planets still get a deterministic
system.

## Stars

Each star has a temperature, radius, luminosity and mass. Temperature sets
the blackbody colour, luminosity sets how much light reaches each planet
(and so its climate), and mass sets the orbital periods. A shared stellar
model derives consistent values for main-sequence stars, giants and white
dwarfs, and gives an approximate spectral class. Details:
[STARS.md](STARS.md).

`StarSurfaceRenderer` shows a star close up. By default it uses a
**cinematic** style that deliberately exaggerates: a churning, white-hot
plasma surface with dark cool pockets, scarred active regions, a limb that
burns instead of darkening, flame tongues licking off the edge and bright
erupting loops. The star's temperature sets the palette: every view (the
system view and both close-up styles) uses the same spectral-class colour,
so a red dwarf is red-orange, the Sun yellow-white and an A star
white-blue wherever it is shown.
`style = .realistic` switches to the physical model described below, and
`style = .system` shows the System view's smooth glowing disc close up.

| | |
| --- | --- |
| ![Active Sun-like star](images/star-sun-active.jpg) | ![Plasma close-up](images/star-granulation.jpg) |
| Cinematic: an active Sun-like star | Close to the surface |
| ![M dwarf](images/star-m-dwarf.jpg) | ![A-type star](images/star-a-type.jpg) |
| M dwarf: smouldering red-orange | A-type star: white-blue |

![Realistic style](images/star-sun-realistic.jpg)

*The same active Sun in the realistic style.* It models:
- **Granulation**: convection cells over the whole photosphere, larger on
  giants, absent on hot stars without a convective envelope.
- **Sunspots** in bipolar groups (umbra and penumbra). Over an activity
  cycle the spot belts drift from about 30° latitude towards the equator
  (Spörer's law), and pairs are tilted (Joy's law).
- **Faculae**: bright patches around active regions, mostly near the limb.
- **Limb darkening**: the disc is dimmer and redder towards its edge.
- **Differential rotation**: the equator turns faster than the poles.
- **Flares**: short, intense brightenings near active regions.
- **Chromosphere, prominences and corona**: a thin red H-alpha rim, a
  corona with equatorial streamers and polar plumes, and prominences:
  bundles of magnetic loops anchored on the surface in the spot belts
  (active regions) or the polar crown (long, tall quiescent ones). They
  turn with the star's differential rotation, glow red above the limb and
  show as dark filaments where they lie in front of the disc.

`StarSurface.typical(temperatureK:)` picks a fitting activity level for the
spectral type: very active M dwarfs, a Sun-like cycle for G and K stars and
quiet, fast-rotating A stars.

## Variable stars and eclipsing binaries

Stars can vary in brightness, temperature and size. Real periods are kept
as data, but the views play one full cycle in a few seconds so the change
is visible.

| Kind | Example | What changes |
| --- | --- | --- |
| Cepheid | δ Cephei, 5.4 days | Fast rise, slow decline; the star swells and cools |
| RR Lyrae | RR Lyrae, 0.57 days | Sharper, larger pulsation of an old horizontal-branch star |
| Mira | Mira, 332 days | Long-period red giant, about a magnitude of smooth variation |
| Semi-regular | Betelgeuse, about 420 days | Several overlapping irregular cycles |
| Eclipsing binary | Algol, 2.87 days | A companion passes in front of the star |

Pulsating stars change radius, temperature and luminosity in step (the
radius lags the light by a quarter cycle), both in the close-up and in the
system view, where the planets' daylight follows the star. What you see
follows the light curve: the brightest frame is the light maximum, and the
change in size is kept small.

| | |
| --- | --- |
| ![Algol in eclipse](images/variable-algol-eclipse.jpg) | ![Algol in the system view](images/variable-algol-system.jpg) |
| Algol close up: the cooler companion covers the primary | Algol's companion orbiting in the system view |

For eclipsing binaries the companion is drawn as a real star: a cooler,
limb-darkened sphere on an inclined orbit that physically covers the
primary, lit on its inner face by the primary's light. Whether there is an
eclipse depends on where you look from: the built-in light curve is the one
seen from Earth, and seen from above the orbit Algol does not dim at all.
Hosts can get the brightness and light curve for any viewing direction, so
a graph can match the camera.

## Asteroid belts and debris disks

Belts are clouds of thousands of small bodies, each on its own Keplerian
orbit solved on the GPU every frame, so inner bodies visibly overtake outer
ones. A faint dust band adds the diffuse light of the unresolved material
and brightens when seen edge-on.

| | |
| --- | --- |
| ![Main asteroid belt](images/belt-main.jpg) | ![Kuiper belt](images/belt-kuiper.jpg) |
| The main belt with Kirkwood gaps from Jupiter's resonances | The icy Kuiper belt beyond Neptune |
| ![β Pictoris](images/disk-beta-pictoris.jpg) | ![Fomalhaut](images/disk-fomalhaut.jpg) |
| β Pictoris: a young, dusty, edge-on disk | Fomalhaut's narrow debris ring |

- **Compositions**: rocky (grey-brown), icy (blue-white) and dusty (mostly
  diffuse light).
- **Resonance gaps**: Kirkwood gaps at mean-motion resonances with a planet
  (for example 3:1, 5:2 and 2:1 with Jupiter), placed with Kepler's third
  law.
- **Real systems** as presets: the Sun's main belt and Kuiper belt,
  Fomalhaut, Vega, β Pictoris and the two belts of ε Eridani.

## The habitable zone

The circumstellar habitable zone, where an Earth-like planet could keep
liquid water on its surface, follows from the star's temperature and
luminosity using the climate model of Kopparapu et al. (2014):

- **Conservative zone**: from the runaway greenhouse limit to the maximum
  greenhouse limit (about 0.95–1.68 AU for the Sun).
- **Optimistic zone**: from "recent Venus" to "early Mars" (about
  0.75–1.77 AU for the Sun).

![The Sun's habitable zone and belts](images/system-habitable-zone.jpg)

The system view draws it as a soft band in the orbital plane, from warm
orange at the inner edge through green to cool blue at the outer edge, with
thin lines at the conservative limits. Planets inside the zone get a green
marker. The zone is computed, never stored, so it always matches the star.

## Stellar-mass black holes

`BlackHoleRenderer` ray-traces a black hole of a few to tens of solar
masses, the kind found in X-ray binaries and in Gaia's dormant binaries.

| | |
| --- | --- |
| ![Black hole with accretion disk](images/bh-disk.jpg) | ![Black hole without disk](images/bh-shadow.jpg) |
| Thin accretion disk, lensed over and under the shadow | Without a disk: the shadow and the lensed star field |
| ![Lensed companion](images/bh-lensed-companion.jpg) | ![Mass transfer](images/bh-mass-transfer.jpg) |
| Gaia BH1: the companion behind the hole is bent into arcs | Roche-lobe overflow: a gas stream feeds the disk |

- **Curved space**: light rays follow the exact Schwarzschild geodesics
  for every pixel, which produces the photon sphere, the black shadow
  (about 2.6 Schwarzschild radii across) and the lensing of the background
  sky, including a host's own star map.
- **Accretion disk** (can be switched off): a thin disk from the innermost
  stable orbit outwards, with the Novikov–Thorne temperature profile.
  Gravitational redshift and Doppler beaming make the approaching side
  brighter and bluer and the receding side dimmer and redder.
- **Companion stars** are lensed along the bent rays as well. Presets cover
  a dormant binary (Gaia BH1), a wind-fed X-ray binary (Cygnus X-1), an
  eccentric orbit (Gaia BH3) and Roche-lobe overflow.
- **Mass transfer**: a donor star that fills its Roche lobe is drawn as a
  teardrop pinched towards the inner Lagrange point. A ballistic gas stream
  from the restricted three-body problem falls onto the disk rim and makes
  a hot spot, and the donor's inner face is heated by the disk's X-rays.

![Cygnus X-1](images/bh-cygnus-x1.jpg)

## What is physical and what is presentation

Physical inputs (temperatures, radii, luminosities, masses, orbits, belt
radii, variable-star periods) are used as given and drive colour, light,
climate and motion. Some things are deliberately adapted for the screen:
distances and sizes in the system view are compressed, variable-star and
black-hole orbits play at display speed, the black hole's companion
distance is shown in Schwarzschild radii rather than to scale, and exposure
and bloom are tuned so that both dim and bright stars stay readable.
[STARS.md](STARS.md) lists which values are which.

## Making the images

```sh
swift run -c release planet-shots <dir> 1280 800            # planets
SURFACE=1 swift run -c release planet-shots <dir> 1280 800  # ground views
STARSURFACE=1 swift run -c release planet-shots <dir> 1280 800
BLACKHOLE=1 swift run -c release planet-shots <dir> 1280 800
```

`SHOT=<prefix>` limits the planet set. The system, belt and variable-star
images come from the render tests: `PLANGEN3_SHOTS=<dir> swift test`.
