# CYGNO-MC

Geant4 detector simulation for CYGNO.

Physics: EM option4 electronic stopping; low-energy ions add ZBL-screened nuclear scattering (`external/TestEm7`) with local recoil deposition, and nuclear-recoil hits get an SRIM/TRIM quenching factor.
Notes: [screening](docs/cygno04_screening_technical_note.pdf), [TRIM comparison](docs/cygno_mc_trim_comparison.pdf).

## Build and run

Requires ROOT 6 and Geant4; CADMesh 2 is bundled.

| Tested environment | Geant4 | ROOT    |
| ------------------ | ------ | ------- |
| Local              | 11.4.0 | 6.36.08 |
| CNAF               | 11.2.0 | 6.30.02 |

Load the ROOT/Geant4 environments; set `Geant4_DIR`/`ROOT_DIR` to their CMake package directories if needed. From a common parent directory:

```sh
git clone git@github.com:CYGNUS-RD/CYGNO-MC.git
git clone git@github.com:CYGNUS-RD/geometry.git
cmake -S CYGNO-MC -B CYGNO-MC-build
cmake --build CYGNO-MC-build -j
cd CYGNO-MC-build
G4FORCENUMBEROFTHREADS=2 ./CYGNO ../CYGNO-MC/macro/first_run.mac
```

This example simulates 50 carbon-14 events and writes `14C_test.root` in the build directory.
Look for `Geometry mode: CAD v4` in the terminal output to confirm that the v4 geometry loaded.

Run `./CYGNO` for the interactive interface. Commands: [CYGNOCommandsREADME.md](CYGNOCommandsREADME.md).
The current CMake configuration forces Debug builds.

## Geometry

Default: `../geometry/cygno04_v4_ASCII/`. Missing CAD uses the nominal analytic detector; incomplete CAD reports an error.
v4 includes the 16 PMTs and sockets (`cad_PMT_physical`, `cad_PMTSocket_physical`); their materials are placeholders (solid borosilicate glass) until the real masses are known.
Select legacy v3 with `CYGNO_GEOMETRY_PATH=../geometry/cygno_04_v3_ASCII ./CYGNO run.mac`.
Isotope input examples are in `backgrounds/`.

## Batch jobs

- [CNAF (HTCondor)](scripts/batch-jobs.md#cnaf-jobs) for a single macro or a background campaign.
- [LNGS (PBS)](scripts/batch-jobs.md#pbs-jobs) for splitting an event total or an isotope list across jobs.
