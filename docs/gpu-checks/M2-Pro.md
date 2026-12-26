# Golden images on Apple M2 Pro (#134)

Run with `scripts/gpu-check.sh` on commit 20b072b. Goldens were recorded on an Apple M1.

```
commit: 20b072b5979ca303a77e65a45c6216b26b9695df (gpu-check)
dirty: 0 changed files
ProductName:		macOS
ProductVersion:		27.4
BuildVersion:		26D5036g
swift-driver version: 1.168.6 Apple Swift version 6.4.2 (swiftlang-6.4.2.1.9 clang-2100.4.1.1)
      Chipset Model: Apple M2 Pro
      Total Number of Cores: 19
      Metal Support: Metal 4
Test run with 135 tests in 25 suites passed after 488.119 seconds.
Test run with 0 tests in 0 suites passed after 0.001 seconds.
Test run with 16 tests in 2 suites passed after 0.553 seconds.
Test run with 125 tests in 21 suites passed after 8.388 seconds.
```

```
scene                       meanDeltaE  p99DeltaE  changedPercent  passes
planet-earthlike            0.000       0.00       0.000           yes
planet-earthlike-night      0.000       0.00       0.000           yes
planet-earthlike-weather    0.000       0.00       0.000           yes
planet-earthlike-night-low  0.000       0.00       0.000           yes
planet-airless              0.000       0.00       0.000           yes
planet-jupiter              0.000       0.00       0.000           yes
planet-saturn               0.000       0.00       0.000           yes
planet-ice-giant            0.000       0.00       0.000           yes
planet-magma                0.000       0.00       0.000           yes
planet-mars                 0.000       0.00       0.000           yes
planet-io                   0.000       0.00       0.000           yes
planet-moon                 0.000       0.00       0.000           yes
star-sun                    0.000       0.00       0.000           yes
star-sun-realistic          0.000       0.00       0.000           yes
star-m-dwarf                0.000       0.00       0.000           yes
star-altair                 0.000       0.00       0.000           yes
star-red-giant              0.000       0.00       0.000           yes
star-mira                   0.000       0.00       0.000           yes
star-betelgeuse             0.000       0.00       0.000           yes
star-rigel                  0.000       0.00       0.000           yes
star-wr104                  0.000       0.00       0.000           yes
star-eta-carinae            0.000       0.00       0.000           yes
bh-isolated                 0.000       0.00       0.000           yes
bh-gaiaBH1Like              0.000       0.00       0.000           yes
bh-rocheOverflowLike        0.000       0.00       0.000           yes
ns-vela                     0.000       0.00       0.000           yes
ns-magnetar                 0.000       0.00       0.000           yes
binary-w-uma                0.000       0.00       0.000           yes
binary-aw-uma               0.000       0.00       0.000           yes
binary-beta-lyrae           0.192       4.27       0.767           yes
nebula-ring-nebula          0.000       0.00       0.000           yes
nebula-helix-nebula         0.000       0.00       0.000           yes
nebula-cat-s-eye-nebula     0.000       0.00       0.000           yes
nebula-butterfly-nebula     0.000       0.00       0.000           yes
nebula-cassiopeia-a         0.000       0.00       0.000           yes
nebula-veil-nebula          0.000       0.00       0.000           yes
nebula-crab-nebula          0.000       0.00       0.000           yes
nebula-ring-fast            0.000       0.00       0.000           yes
disk-hl-tauri               0.000       0.00       0.000           yes
disk-tw-hydrae              0.000       0.00       0.000           yes
disk-transition-disk        0.000       0.00       0.000           yes
system-sol                  0.000       0.00       0.000           yes
system-comets               0.000       0.00       0.000           yes
system-fomalhaut            0.000       0.00       0.000           yes
system-psr-b1257            0.000       0.00       0.000           yes
```
