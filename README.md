# CYGNO-MC

Geant4 detector simulation for CYGNO.

Physics: EM option4 electronic stopping; low-energy ions add ZBL-screened nuclear scattering (`external/TestEm7`) with local recoil deposition, and nuclear-recoil hits get an SRIM/TRIM quenching factor.
Notes: [screening](docs/cygno04_screening_technical_note.pdf), [TRIM comparison](docs/cygno_mc_trim_comparison.pdf).

## Build and run

Requires ROOT 6 and Geant4; CADMesh 2 is bundled.

| Tested environment | Geant4 | ROOT |
| --- | --- | --- |
| Local | 11.4.0 | 6.36.08 |
| CNAF | 11.2.0 | 6.30.02 |

Load the ROOT/Geant4 environments; set `Geant4_DIR`/`ROOT_DIR` to their CMake package directories if needed. From a common parent directory:

```sh
git clone git@github.com:CYGNUS-RD/CYGNO-MC.git
git clone git@github.com:CYGNUS-RD/geometry.git
cmake -S CYGNO-MC -B CYGNO-MC-build
cmake --build CYGNO-MC-build -j
cd CYGNO-MC-build
./CYGNO /path/to/run.mac
```

Run `./CYGNO` for the interactive interface. Commands: [CYGNOCommandsREADME.md](CYGNOCommandsREADME.md).
The current CMake configuration forces Debug builds.

## Geometry

Default: `../geometry/cygno04_v4_ASCII/`. Missing CAD uses the nominal analytic detector; incomplete CAD reports an error.
v4 includes the 16 PMTs and sockets (`cad_PMT_physical`, `cad_PMTSocket_physical`); their materials are placeholders (solid borosilicate glass) until the real masses are known.
Select legacy v3 with `CYGNO_GEOMETRY_PATH=../geometry/cygno_04_v3_ASCII ./CYGNO run.mac`.
Isotope input examples are in `backgrounds/`.

## CNAF jobs

Follow [mycondor: Submit job to CNAF](https://github.com/CYGNUS-RD/mycondor#submit-job-to-cnaf).
Validated on the CNAF queue with the v4 geometry including PMTs, sockets and the expanded PMMA/Cu
meshes, ROOT output retrieval and the master branch (`../cnaf_queue/VALIDATION_REPORT.md`).

**Environment** — run `cygno_setup` on the notebook before building: it sources exactly the
LCG_105 ubuntu2204-gcc11 view (plus `setup_digi.sh`) that the workers use, so the local build
matches the queue environment. The worker image is `cygno-wn_v2.4.sif`; never change `IMAGE` in
`subber.sh`.

**Folders** — names are free. Keep the send payload light in a send folder (e.g.
`send/<name>/`) and an edited copy of `subber.sh` from `/cvmfs/sft-cygno.infn.it/config/templates/`
in a launch folder (e.g. `send/<name>_launch/` or `/private/launch/CYGNO-MC_subber/`). Submission
(`source ./subber.sh`) and later `cygno_htc -f` both happen in the launch folder.

**Payload** — send the least needed: ≤10 MB ideal, ≤30 MB hard. The geometry does not have to
travel with the job: it is already in the sim bucket (`cygno-sim/geometry/cygno04_v4_ASCII/*.stl`,
updated 2026-11-26 with PMTs and sockets). S3 has no directory objects, so fetch it inside the
worker either per file
(`wget https://s3.cr.cnaf.infn.it:7480/cygno:cygno-sim/geometry/cygno04_v4_ASCII/<file>.stl`)
or better from the tarball uploaded once to `cygno-sim/geometry/geo_v4.tar.gz` (≈4.3 MB).

Create `run_mc.sh` in the send folder (the templates supply the worker software environment):

```sh
#!/bin/bash
wget -q https://s3.cr.cnaf.infn.it:7480/cygno:cygno-sim/geometry/geo_v4.tar.gz  # or per-file wgets
tar -xzf geo_v4.tar.gz
export CYGNO_GEOMETRY_PATH="$PWD/cygno04_v4_ASCII"
export G4FORCENUMBEROFTHREADS=2   # match CPUs in subber.sh; worker env does not see subber variables
chmod +x ./CYGNO
./CYGNO run.mac > cygno_out.log 2>&1
RC=$?; tail -n 10 cygno_out.log; exit $RC
```

`chmod +x run_mc.sh` (the templates chmod `EXECUTE` anyway). Then fill the knobs of the
`subber.sh` copy:

```sh
export BATCHNAME="<user>_val_<name>_$(date +%Y%m%d_%H%M%S)"   # unique; logs under logs/<BATCHNAME>/
export CE=2                       # ce02, the CYGNO pool
export CPUs=2                     # flexible (reco typically uses 8); memory is automatic 2 GB per core
export EXECUTEPATH="/jupyter-workspace/private/<send folder>"   # worker-visible absolute path
export EXECUTE="run_mc.sh"        # must live inside EXECUTEPATH
export ARGUMENTS="run.mac"
export OTHERFILE="${EXECUTEPATH}/"   # whole folder: executable, macro, small inputs
declare -a FILENAMES=("<out>.root" "cygno_out.log")   # outputs written to ./ by the executable
export ENDPOINT_URL='https://s3.cr.cnaf.infn.it:7480/'   # do not change
export BACKET=cygno-sim           # MC/sim; cygno-analysis for reconstruction
export TAG=users/dfiorina/<campaign>  # no ending slash; lowercase; dedicated subfolder per dataset/run
```

Submit, watch, retrieve, verify and cancel, all from the launch folder:

```sh
source ./subber.sh       # submits; the ClusterID is echoed (cygno_htc is already configured; no -t)
cygno_htc -m             # JobStatus: 1 idle → 2 running → 4 done, 5 = HOLD
cygno_htc -f JOBID CEID  # fetches condor .log/.out/.error + return_<BATCHNAME>.log into the launch folder
wget -O <file> "https://s3.cr.cnaf.infn.it:7480/cygno:<BACKET>/<TAG>/<file>"  # ROOT + cygno_out.log come from the bucket, not from -f
cygno_htc -r JOBID CEID  # once retrieval is complete: cancel the job (completed jobs otherwise stay in the schedd queue)
```

A run passes when `return_<BATCHNAME>.log` shows `Main program return: 0` and `copy file <F>: 0`
for every `FILENAMES` entry; `cygno_out.log` must show `Geometry mode: CAD v4` and the ROOT tree
`tree1` must hold the requested event count.

### Many jobs (background campaigns)

First prepare one macro per job with the PBS script in debug mode, which writes the macros (isotope, events, output name, random seeds) without submitting:

```sh
python3 scripts/submit_jobs_lngs.py -d -m CYGNO04_camera_lens -f CameraLensActivity.txt -e 100000 \
  --tag CYGNO04_CameraLens --codedir . --builddir ../CYGNO-MC-build --outdir /path/to/work -t /path/to/work/tmp/
```

Then submit one CNAF job per macro; each job folder gets the macro, `CYGNO` and a `run_mc.sh`
(the geometry is fetched inside the worker from the bucket), and a filled copy of `subber.sh` is
sourced from the launch folder:

```sh
scripts/submit_cnaf.sh -m /path/to/work/pbs_workdir/CYGNO04_CameraLens -s launch/CYGNO-MC_subber/subber.sh \
  -x ../CYGNO-MC-build/CYGNO -u https://s3.cr.cnaf.infn.it:7480/cygno:cygno-sim/geometry/geo_v4.tar.gz \
  -T users/<user>/CYGNO04_CameraLens -w cnaf_jobs -k
```

`-k` only prepares the folders; check one `launch/CYGNO-MC_subber/subber_<job>.sh`, then rerun without `-k`.
`-g geo_v4.tar.gz` still works (the tarball travels with each job) but `-u` is preferred: the payload
is then just the executable + macro (≈10 MB) and the worker wget's the geometry from the bucket.
Each job uploads `<job>.root` and `<job>.log` to the bucket path given by `-T`;
`-c` sets CPUs and Geant4 threads (default 2, flexible).
Submitted jobs are listed in `cnaf_jobs/submitted.txt` and skipped on reruns; after
`cygno_htc -f JOBID CEID` (run in the launch folder), `return_<BATCHNAME>.log` holds the job's
exit code (`Main program return: 0` = success) and each upload's exit code; download the ROOT/log
files from the bucket via wget and then cancel with `cygno_htc -r JOBID CEID`. Memory/disk are
automatic — trust subber (no `request_memory`/`request_disk`).

## PBS jobs

`scripts/submit_jobs_lngs.py` (Python 3) submits to the `cygno` PBS queue at LNGS; site paths are in `scripts/config_lngs.py` and the worker environment is set at the top of the script.
Each job gets a copy of the macro template with its own event count, output name and random seeds (`/random/setSeeds`).
Basic PBS commands: <https://www.bo.infn.it/alice/introgrd/pbsabout/node17.html>

Split 100M events into 100 jobs:

```sh
python3 scripts/submit_jobs_lngs.py -m CYGNOtest_surface_gamma --tag ext_gamma -n 100000000 -e 1000000 --builddir ../CYGNO-MC-build/ --outdir ./
```

* `-m` macro template in `macro/`, without the `.mac` extension
* `-n` total number of events
* `-e` events per job
* `--tag` simulation tag; outputs go in a directory with this name
* `--builddir` directory containing the `CYGNO` executable
* `--outdir` output path

Output is saved in `<outdir>/pbs_outputs/<tag>`; per-job logs and macro copies go in `pbs_logs/` and `pbs_workdir/`.
Use `--retry` with the same tag to resubmit jobs whose output is missing.

Submit one job set per isotope from a list, e.g. the camera lens radioactivity; each isotope's NEvents is split into jobs of `-e` events:

```sh
python3 scripts/submit_jobs_lngs.py -m CYGNO04_camera_lens --tag CYGNO04_CameraLens -f CameraLensActivity.txt -e 100000 --builddir ../CYGNO-MC-build/
```

`-f` names a file in `backgrounds/` with columns Name, Z, A, NEvents (optionally IonicCharge and ExcitationEnergy[keV] before NEvents, for metastable states); `-n` is then ignored.
Its name must start with a material key of `MATERIALS` in `config_lngs.py` or contain `Activity`; the prefix names the outputs.
The template sets the source volume with `/gps/pos/confine` (e.g. `camera_lens_L`, `cad_PMT_physical`); `/gps/ion`, `/run/beamOn`, `/CYGNO/outfile` and `/random/setSeeds` are rewritten per job. The `-k/--confine` option is parsed but not applied.
