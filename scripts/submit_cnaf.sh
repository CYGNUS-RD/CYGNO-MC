#!/bin/bash
# Submit one CNAF job (HTCondor via cygno_htc / mycondor subber.sh) per Geant4 macro.
#
# The macros are prepared beforehand, e.g. with
#   python3 scripts/submit_jobs_lngs.py -d -m <template> -f <List>Activity.txt -e 100000 \
#       --tag <tag> --codedir <CYGNO-MC> --builddir <build> --outdir <dir>
# which writes one macro per job (isotope, events, output name, random seeds)
# into <dir>/pbs_workdir/<tag>/ without submitting anything.
#
# For each macro this script creates a job folder (macro, CYGNO, run_mc.sh), fills a copy of
# subber.sh and sources it from the launch directory, as in the single-job procedure of the README.
#
# Geometry: prefer -u (the worker wget's the geometry tarball from the bucket; the payload is then
# just the executable + macro). -g sends the tarball with every job — heavier payloads.
set -euo pipefail

usage() {
  cat <<EOF
Usage: $(basename "$0") -m MACRODIR -s SUBBER -x CYGNO -T TAG [options]

  -m DIR    directory containing the job macros (*.mac)
  -s FILE   edited copy of subber.sh in the launch folder (from /cvmfs/sft-cygno.infn.it/config/templates/)
  -x FILE   CYGNO executable
  -u URL    geometry tarball URL in the bucket, wget'd inside the worker (preferred)
  -g FILE   geometry archive sent with every job, e.g. geo_v4.tar.gz containing cygno04_v4_ASCII/
  -d DIR    geometry folder name inside the tarball (default: cygno04_v4_ASCII; used with -u)
  -T TAG    output path in the bucket; any prefix is allowed — prefer a dedicated subfolder
            under users/dfiorina/ (or From_queue/ for shared campaign folders)
  -w DIR    folder for the job directories (default: ./cnaf_jobs)
  -c N      CPUs and Geant4 threads per job (default: 2, flexible)
  -p SEC    pause between submissions (default: 1)
  -k        prepare the job folders and subber copies only, do not submit
  -h        show this help

Environment: LIST_SEP separates the entries of OTHERFILE (default: space).
Submitted job names are appended to <work dir>/submitted.txt; rerunning skips them.
EOF
}

MACRODIR="" SUBBER="" CYGNO_BIN="" GEO_TGZ="" GEO_URL="" GEO_DIRNAME="cygno04_v4_ASCII" OUT_TAG=""
WORK="./cnaf_jobs" CPUS=2 PAUSE=1 DRYRUN=0
LIST_SEP="${LIST_SEP:- }"

while getopts "m:s:x:g:u:d:T:w:c:p:kh" opt; do
  case $opt in
    m) MACRODIR=$OPTARG ;;
    s) SUBBER=$OPTARG ;;
    x) CYGNO_BIN=$OPTARG ;;
    g) GEO_TGZ=$OPTARG ;;
    u) GEO_URL=$OPTARG ;;
    d) GEO_DIRNAME=$OPTARG ;;
    T) OUT_TAG=$OPTARG ;;
    w) WORK=$OPTARG ;;
    c) CPUS=$OPTARG ;;
    p) PAUSE=$OPTARG ;;
    k) DRYRUN=1 ;;
    h) usage; exit 0 ;;
    *) usage; exit 1 ;;
  esac
done

die() { echo "ERROR: $*" >&2; exit 1; }

[[ -n $MACRODIR && -n $SUBBER && -n $CYGNO_BIN && -n $OUT_TAG ]] || { usage; exit 1; }
[[ -n $GEO_TGZ || -n $GEO_URL ]] || { usage; exit 1; }
[[ -d $MACRODIR ]] || die "macro directory $MACRODIR not found"
[[ -f $SUBBER ]] || die "subber template $SUBBER not found"
[[ -x $CYGNO_BIN ]] || die "CYGNO executable $CYGNO_BIN not found or not executable"
[[ $CPUS =~ ^[0-9]+$ && $CPUS -ge 1 && $CPUS -le 32 ]] || die "CPUs must be between 1 and 32"
if [[ ! $OUT_TAG == users/dfiorina/* ]]; then
  echo "note: TAG $OUT_TAG is not under users/dfiorina/ — allowed, but prefer a dedicated subfolder there"
fi

abspath() { (cd "$(dirname "$1")" && echo "$PWD/$(basename "$1")"); }
SUBBER=$(abspath "$SUBBER")
CYGNO_BIN=$(abspath "$CYGNO_BIN")
GEO_TGZ=$( [[ -n $GEO_TGZ ]] && abspath "$GEO_TGZ" || echo "" )
SUBDIR=$(dirname "$SUBBER")             # launch folder / subber subfolder
LAUNCH=$(dirname "$SUBDIR")             # launch folder (submission dir)
SUBREL=$(basename "$SUBDIR")
CODEDIR=$(cd "$(dirname "$0")/.." && pwd)

if [[ -n $GEO_TGZ ]]; then
  GEO_NAME=$(basename "$GEO_TGZ")
  GEO_DIR=$(tar -tzf "$GEO_TGZ" | awk -F/ 'NR==1{d=$1} END{print d}')   # read all: head would SIGPIPE tar under pipefail
  [[ -n $GEO_DIR ]] || die "cannot read the top folder of $GEO_TGZ"
else
  GEO_NAME=$(basename "$GEO_URL")
  GEO_DIR=$GEO_DIRNAME
  curl -sI "$GEO_URL" | head -1 | grep -q " 200 " || die "geometry URL not reachable: $GEO_URL"
fi

# Every variable this script fills must exist in the template (cvmfs writes `declare -a FILENAMES=`).
ASSIGN='[[:space:]]*(export[[:space:]]+|declare[[:space:]]+-a[[:space:]]+)?'
for v in EXECUTEPATH EXECUTE CPUs OTHERFILE FILENAMES BATCHNAME TAG; do
  grep -qE "^$ASSIGN$v=" "$SUBBER" \
    || die "variable $v not found in $SUBBER; adapt set_var calls to the template"
done

# Replace the assignment of variable $2 in file $1 with value $3.
set_var() {
  local value=${3//\\/\\\\}
  value=${value//&/\\&}
  value=${value//#/\\#}
  [[ $value == \(* ]] || value="\"$value\""   # a bash array value stays unquoted
  sed -i -E "s#^($ASSIGN$2=).*#\1${value}#" "$1"
}

join() { local IFS="$LIST_SEP"; echo "$*"; }

mkdir -p "$WORK"
WORK=$(cd "$WORK" && pwd)
touch "$WORK/submitted.txt"

shopt -s nullglob
macros=("$MACRODIR"/*.mac)
[[ ${#macros[@]} -gt 0 ]] || die "no .mac files in $MACRODIR"
echo "${#macros[@]} macros, geometry $GEO_DIR, $CPUS CPUs, output $OUT_TAG"

n_new=0
for mac in "${macros[@]}"; do
  name=$(basename "$mac" .mac)
  if grep -qxF "$name" "$WORK/submitted.txt"; then
    echo "skip $name (already submitted)"; continue
  fi
  outfile=$(awk '$1=="/CYGNO/outfile"{print $2}' "$mac" | tail -1)
  [[ -n $outfile ]] || die "$mac has no /CYGNO/outfile"
  grep -q "^/random/setSeeds" "$mac" || die "$mac has no /random/setSeeds; jobs would repeat the same events"

  jobdir="$WORK/$name"
  mkdir -p "$jobdir"
  cp "$mac" "$jobdir/run.mac"
  ln -sf "$CYGNO_BIN" "$jobdir/CYGNO"
  if [[ -n $GEO_TGZ ]]; then
    ln -sf "$GEO_TGZ" "$jobdir/$GEO_NAME"
    inputs=("$jobdir/CYGNO" "$jobdir/run.mac" "$jobdir/$GEO_NAME")
    geo_fetch=""
  else
    inputs=("$jobdir/CYGNO" "$jobdir/run.mac")
    geo_fetch="wget -q $GEO_URL || exit 3"
  fi
  cp "$CODEDIR/scripts/check_job_output.py" "$jobdir/"
  inputs+=("$jobdir/check_job_output.py")
  if grep -q "input_distribution" "$mac"; then
    ln -sfn "$CODEDIR/input_distribution" "$jobdir/input_distribution"
    inputs+=("$jobdir/input_distribution")
  fi

  cat > "$jobdir/run_mc.sh" <<EOF
#!/bin/bash
set -e
trap 'rc=\$?; if [[ \$rc -ne 0 && -f "$outfile.root" ]]; then mv -f "$outfile.root" "$outfile.root.incomplete"; fi' EXIT
if [[ -f "$outfile.root" ]]; then mv -f "$outfile.root" "$outfile.root.incomplete"; fi
$geo_fetch
tar -xzf $GEO_NAME
export CYGNO_GEOMETRY_PATH="\$PWD/$GEO_DIR"
test -d "\$CYGNO_GEOMETRY_PATH"
export G4FORCENUMBEROFTHREADS=$CPUS
chmod +x ./CYGNO
./CYGNO run.mac > "$name.log" 2>&1 || { rc=\$?; tail -n 10 "$name.log"; exit "\$rc"; }
python3 check_job_output.py "$outfile.root" "$name.log" run.mac >> "$name.log" 2>&1 || { tail -n 10 "$name.log"; exit 1; }
tail -n 10 "$name.log"
EOF
  chmod +x "$jobdir/run_mc.sh"

  sub="$SUBDIR/subber_$name.sh"
  cp "$SUBBER" "$sub"
  set_var "$sub" EXECUTEPATH "$jobdir"
  set_var "$sub" EXECUTE "run_mc.sh"
  set_var "$sub" CPUs "$CPUS"
  set_var "$sub" OTHERFILE "$(join "${inputs[@]}")"
  set_var "$sub" FILENAMES "(\"$outfile.root\" \"$name.log\")"
  set_var "$sub" BATCHNAME "${name}_$(date +%Y%m%d_%H%M%S)"
  set_var "$sub" TAG "$OUT_TAG"

  if [[ $DRYRUN -eq 1 ]]; then
    echo "prepared $name -> $sub"; continue
  fi
  echo "submitting $name"
  (set +euo pipefail; cd "$LAUNCH" && source "$SUBREL/subber_$name.sh") > "$jobdir/submit.log" 2>&1 \
    || die "submission of $name failed, see $jobdir/submit.log"
  echo "$name" >> "$WORK/submitted.txt"
  n_new=$((n_new + 1))
  sleep "$PAUSE"
done

echo "done: $n_new submitted now, $(wc -l < "$WORK/submitted.txt") in total ($WORK/submitted.txt)"
