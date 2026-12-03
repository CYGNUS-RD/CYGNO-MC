# Batch jobs

## CNAF jobs

Run `cygno_setup` on the CNAF notebook before building CYGNO so it uses the same software as the
worker image (`cygno-wn_v2.4.sif`). Copy `subber.sh` from `/cvmfs/sft-cygno.infn.it/config/templates/`
into a launch folder. See the [mycondor submission guide](https://github.com/CYGNUS-RD/mycondor#submit-job-to-cnaf).

For both workflows, the worker downloads the v4 geometry from `cygno-sim/geometry/geo_v4.tar.gz`
(about 7 MB). This keeps the send folder near the 10 MB target. Individual meshes are also in
`cygno-sim/geometry/cygno04_v4_ASCII/` and can be fetched by filename. The v4 geometry with PMTs,
sockets and expanded PMMA/Cu meshes has been tested on the queue through ROOT output retrieval.

### Single job

Put `CYGNO`, `scripts/check_job_output.py`, your macro (named `run.mac`) and any small inputs in a send folder separate from
the launch folder. Create `run_mc.sh` in the send folder and make it executable with
`chmod +x run_mc.sh`. The template supplies the worker software environment.

```sh
#!/bin/bash
set -e
outfile="<out>.root"              # match /CYGNO/outfile in run.mac
trap 'rc=$?; if [[ $rc -ne 0 && -f "$outfile" ]]; then mv -f "$outfile" "$outfile.incomplete"; fi' EXIT
wget -q https://s3.cr.cnaf.infn.it:7480/cygno:cygno-sim/geometry/geo_v4.tar.gz || exit 1
tar -xzf geo_v4.tar.gz || exit 1
export CYGNO_GEOMETRY_PATH="$PWD/cygno04_v4_ASCII"
test -d "$CYGNO_GEOMETRY_PATH"
export G4FORCENUMBEROFTHREADS=2   # match CPUs in subber.sh
chmod +x ./CYGNO
./CYGNO run.mac > cygno_out.log 2>&1 || { rc=$?; tail -n 10 cygno_out.log; exit "$rc"; }
python3 check_job_output.py "$outfile" cygno_out.log run.mac >> cygno_out.log 2>&1 || { tail -n 10 cygno_out.log; exit 1; }
tail -n 10 cygno_out.log
```

Edit the settings in your launch copy of `subber.sh`. Replace the placeholders with your paths
and names. The ROOT filename must match `/CYGNO/outfile` in the macro plus `.root`.

```sh
export BATCHNAME="<user>_val_<name>_$(date +%Y%m%d_%H%M%S)"   # logs under logs/<BATCHNAME>/
export CE=2                       # ce02, the CYGNO pool
export CPUs=2                     # memory is allocated automatically at 2 GB per core
export EXECUTEPATH="/jupyter-workspace/private/<send folder>"   # worker-visible absolute path
export EXECUTE="run_mc.sh"
export ARGUMENTS="run.mac"
export OTHERFILE="${EXECUTEPATH}/"
declare -a FILENAMES=("<out>.root" "cygno_out.log")
export ENDPOINT_URL='https://s3.cr.cnaf.infn.it:7480/'
export BACKET=cygno-sim
export TAG="users/<yourusername>/<campaign>"   # lowercase, no trailing slash
```

From the launch folder, run `source ./subber.sh` and note the cluster ID.

### Background campaigns

Run these commands from the CYGNO-MC repository root. First generate one macro per job with the
PBS script. Its `-d` option writes the isotope, event count, output name and random seeds for
each job and skips submission.

```sh
python3 scripts/submit_jobs_lngs.py -d -m CYGNO04_camera_lens -f CameraLensActivity.txt -e 100000 \
  --tag CYGNO04_CameraLens --codedir . --builddir ../CYGNO-MC-build --outdir /path/to/work -t /path/to/work/tmp/
```

Place your edited template at `launch/CYGNO-MC_subber/subber.sh` for this example. Prepare the
job folders and inspect a generated `subber_<job>.sh` alongside the template.

```sh
scripts/submit_cnaf.sh -m /path/to/work/pbs_workdir/CYGNO04_CameraLens -s launch/CYGNO-MC_subber/subber.sh \
  -x ../CYGNO-MC-build/CYGNO -u https://s3.cr.cnaf.infn.it:7480/cygno:cygno-sim/geometry/geo_v4.tar.gz \
  -T "users/<user>/CYGNO04_CameraLens" -w cnaf_jobs -k
```

Remove `-k` and rerun to submit. The script records submitted jobs in `cnaf_jobs/submitted.txt`
and skips them on reruns. Each job uploads its ROOT file and `<job>.log` under the prefix given
by `-T`. Use `-c` to set CPUs and Geant4 threads (default 2). The template handles memory and
disk. To send a local geometry archive with each job, use `-g geo_v4.tar.gz` in place of `-u`.

### Retrieve and check CNAF output

Use the directory from which the template was sourced. For the campaign command above, this is
`launch/`. Check the job status with `cygno_htc -m` (1 idle, 2 running, 4 done, 5 held).

1. When the job finishes, run `cygno_htc -f JOBID CEID` to fetch the Condor logs and
   `return_<BATCHNAME>.log`. Check for `Main program return: 0` and `copy file <F>: 0` for
   each entry in `FILENAMES`.
2. Download the ROOT file and simulation log from the bucket. For each file, substitute its
   name and the job's bucket and tag in
   `wget "https://s3.cr.cnaf.infn.it:7480/cygno:<BACKET>/<TAG>/<file>"`.
3. Check that the simulation log reports `Geometry mode: CAD v4`. With primary output enabled
   (the default), the ROOT tree `tree1` should have one entry per requested event.
4. After checking the retrieved files, run `cygno_htc -r JOBID CEID` to remove the completed
   job from the queue.

## PBS jobs

Run the examples from the CYGNO-MC repository root. The Python 3 script `scripts/submit_jobs_lngs.py` submits to the `cygno` PBS queue at LNGS. Site paths are in `scripts/config_lngs.py`, and the worker environment is set at the top of the submission script.
Each job gets a copy of the macro template with its own event count, output name and random seeds (`/random/setSeeds`).
Basic PBS commands: [https://www.bo.infn.it/alice/introgrd/pbsabout/node17.html](https://www.bo.infn.it/alice/introgrd/pbsabout/node17.html)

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
After the tag's jobs have left the queue, use `--retry` to resubmit missing or incomplete outputs.
Both batch workers and PBS retry checks use Python 3 with PyROOT. Rebuild `CYGNO` to record the
requested events, processed events and expected primary rows in the three bins of `run_counts`.
The checker verifies these counts and both event trees. Zero hit events are valid. For older files
it uses the submitted event count and primary tree, or the master run summary when primary recording was disabled.

Submit one job set per isotope from a list, e.g. the camera lens radioactivity; each isotope's NEvents is split into jobs of `-e` events:

```sh
python3 scripts/submit_jobs_lngs.py -m CYGNO04_camera_lens --tag CYGNO04_CameraLens -f CameraLensActivity.txt -e 100000 --builddir ../CYGNO-MC-build/
```

`-f` names a file in `backgrounds/` with columns Name, Z, A, NEvents (optionally IonicCharge and ExcitationEnergy[keV] before NEvents, for metastable states); `-n` is then ignored.
Its name must start with a material key of `MATERIALS` in `config_lngs.py` or contain `Activity`; the prefix names the outputs.
The template sets the source volume with `/gps/pos/confine` (e.g. `camera_lens_L`, `cad_PMT_physical`); `/gps/ion`, `/run/beamOn`, `/CYGNO/outfile` and `/random/setSeeds` are rewritten per job. The `-k/--confine` option is parsed but not applied.
