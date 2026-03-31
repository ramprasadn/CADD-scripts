# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What This Repository Is

CADD-scripts is the offline scoring pipeline for **CADD v1.7** (Combined Annotation Dependent Depletion), a tool for predicting the deleteriousness of human genetic variants (SNVs and InDels). It supports GRCh37 and GRCh38 genome builds.

## Running CADD

The main entry point is `CADD.sh`:

```bash
# Basic usage (GRCh38 by default, scores only)
./CADD.sh test/input.vcf

# With annotations, GRCh37, custom output
./CADD.sh -a -g GRCh37 -o output_inclAnno_GRCh37.tsv.gz test/input.vcf

# Use conda only (no apptainer/singularity)
./CADD.sh -m test/input.vcf

# Increase cores
./CADD.sh -c 4 test/input.vcf
```

Key flags: `-g` genome build, `-a` include annotations in output, `-m` conda-only, `-c` core count, `-o` output file, `-d` keep temp dir for debugging.

## Installation

```bash
# Interactive install (US server)
./install.sh

# European server (faster from Europe)
./install.sh -b
```

To install conda environments only (without downloading annotations):

```bash
snakemake test/input.tsv.gz --software-deployment-method conda --conda-create-envs-only \
  --conda-prefix envs/conda --configfile config/config_GRCh38_v1.7.yml --snakefile Snakefile -c 1
```

## Testing

Compare output against reference files in `test/`:

```bash
./CADD.sh -o test/my_output_GRCh38.tsv.gz test/input.vcf
# Compare with test/output_GRCh38.tsv.gz

./CADD.sh -a -o test/my_output_inclAnno_GRCh38.tsv.gz test/input.vcf
# Compare with test/output_inclAnno_GRCh38.tsv.gz
```

## Architecture

### Pipeline Orchestration

`CADD.sh` calls `Snakefile` via snakemake, using a temp directory outside the CADD-scripts folder. The `$CADD` environment variable is set to the repo root and used throughout the Snakefile and Python scripts.

### Snakemake Pipeline Flow

```
VCF input
  → decompress (if .vcf.gz)
  → prepare: VCF2vepVCF.py (normalize variants, sort, dedup)
  → prescore: extract_scored.py (look up pre-scored variants, split novel/pre-scored)
  → annotation_vep: VEP (Ensembl Variant Effect Predictor)
  → annotate_esm: ESM protein language model (missense, frameshift, in-frame)
  → annotate_regseq: regulatory CNN (predictVariants.py)
  → annotate_mmsplice: MMSplice splice scores (GRCh38 only)
  → annotation: annotateVEPvcf.py (combine all annotations → TSV)
  → imputation: trackTransformation.py (missing value imputation → CSV)
  → score: predictSKmodel.py | max_line_hierarchy.py | appendPHREDscore.py
  → join: merge pre-scored + novel → final .tsv.gz
```

### Config Files

Located in `config/`. The `CADD.sh` script selects the config based on genome build and whether annotations are included:
- `config_GRCh38_v1.7.yml` / `config_GRCh37_v1.7.yml` — with annotations
- `config_GRCh38_v1.7_noanno.yml` / `config_GRCh37_v1.7_noanno.yml` — scores only

The `ESMbatchsize` config parameter (default: 1) can be increased if a GPU is available to significantly speed up ESM annotation.

### Conda Environments

Multiple separate conda environments are used (in `envs/`):
- `cadd-minimal` (Python 2.7) — core annotation steps: VCF2vepVCF, annotateVEPvcf, trackTransformation, predictSKmodel
- `vep` — Ensembl VEP
- `esm` — ESM protein language model (PyTorch 1.13, fair-esm 2.0)
- `regulatorySequence` — regulatory CNN
- `mmsplice` — MMSplice splice scoring

**Important:** Most Python scripts under `src/scripts/` run under Python 2.7. Only the ESM, RegSeq, and MMSplice tools run under Python 3.

### Data Layout

```
data/
  annotations/      # Large annotation files (~300 GB per build, downloaded separately)
    GRCh38_v1.7/
    GRCh37_v1.7/
  models/           # Scikit-learn models and PHRED conversion tables (included in repo)
    GRCh38/
    GRCh37/
  prescored/        # Optional pre-scored variant files (tsv.gz + tbi)
    GRCh38_v1.7/{incl_anno,no_anno}/
    GRCh37_v1.7/{incl_anno,no_anno}/
```

### Python Scripts (`src/scripts/`)

- `VCF2vepVCF.py` — normalizes VCF variants for VEP input
- `annotateVEPvcf.py` — parses VEP output + reference annotation config to produce flat TSV
- `trackTransformation.py` — imputes missing values per impute config
- `predictSKmodel.py` — applies scikit-learn model
- `max_line_hierarchy.py` — collapses multiple transcript consequences to max
- `appendPHREDscore.py` — converts raw scores to PHRED-scaled C-scores
- `extract_scored.py` — looks up variants in pre-scored files
- `lib/Annotations.py` — annotation track handling
- `lib/tools/esmScore/` — ESM protein language model scoring scripts
- `lib/tools/regulatorySequence/predictVariants.py` — regulatory CNN prediction
- `lib/tools/MMSplice.py` — MMSplice splice score integration

### Schema Validation

`schemas/config_schema.yaml` defines required config fields and is validated by snakemake at startup.
