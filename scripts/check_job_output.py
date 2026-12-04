"""Check the ROOT output of a one-run CYGNO batch job."""
import argparse
import os
import sys


def check_output(filename, log, macro, expected=None):
    import ROOT

    record_primaries = True
    if os.path.isfile(macro):
        with open(macro) as stream:
            for line in stream:
                words = line.partition("#")[0].split()
                if words[:1] == ["/CYGNO/primaryGenerator/fillNtuple"]:
                    record_primaries = len(words) == 1 or words[1].lower() in ("true", "1")
                elif words[:1] == ["/run/beamOn"]:
                    if expected is None and len(words) > 1 and words[1].isdigit():
                        expected = int(words[1])
                    break

    processed = None
    if os.path.isfile(log):
        finished = False
        with open(log, errors="replace") as stream:
            for line in stream:
                if "Batch is interrupted" in line or line.startswith("CYGNO job failed"):
                    raise ValueError("the simulation log reports failure")
                if line.lstrip().startswith("Number of events processed :"):
                    processed = int(line.split()[-1])
                if line.startswith("The simulation took:"):
                    finished = True
        if not finished:
            raise ValueError("simulation did not finish")

    root_file = ROOT.TFile.Open(filename, "READ")
    if not root_file:
        raise ValueError("cannot open ROOT file")
    try:
        if (root_file.IsZombie() or root_file.TestBit(ROOT.TFile.kRecovered)
                or root_file.GetEND() > os.path.getsize(filename)):
            raise ValueError("damaged or recovered ROOT file")
        counters = root_file.Get("run_counts")
        if counters:
            if not counters.InheritsFrom("TH1") or counters.GetNbinsX() != 3:
                raise ValueError("invalid run_counts histogram")
            requested, processed, primary_rows = [counters.GetBinContent(i) for i in (1, 2, 3)]
            if expected is None:
                expected = requested
            if requested != expected or primary_rows not in (0, requested):
                raise ValueError("run counters disagree with the job")
        else:
            # Legacy outputs have no counters. Use the primary tree or the master run log.
            if expected is None or (not record_primaries and processed is None):
                raise ValueError("cannot verify the legacy event count")
            primary_rows = expected if record_primaries else 0
        if processed is not None and processed != expected:
            raise ValueError("processed {} of {} requested events".format(processed, expected))
        for name in ("tree1", "nTuple"):
            tree = root_file.Get(name)
            if not tree or not tree.InheritsFrom("TTree"):
                raise ValueError("missing {} event tree".format(name))
            entries = tree.GetEntries()
            if name == "tree1" and entries != primary_rows:
                raise ValueError("tree1 has {} rows, expected {}".format(entries, primary_rows))
            if name == "nTuple" and entries > expected:
                raise ValueError("more hit events than requested events")
    finally:
        root_file.Close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output")
    parser.add_argument("log")
    parser.add_argument("macro")
    parser.add_argument("--events", type=int)
    args = parser.parse_args()
    try:
        check_output(args.output, args.log, args.macro, args.events)
    except (OSError, ValueError) as error:
        sys.exit("Incomplete CYGNO output {}: {}".format(args.output, error))
