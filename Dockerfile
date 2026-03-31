FROM condaforge/miniforge3:latest
LABEL io.github.snakemake.containerized="true"
LABEL io.github.snakemake.conda_env_hash="2c2e74f6a7392d16830a1aa1a341e3bd0565e62e3bb0bc4932c8008320fbe806"

# Install snakemake (>=8.25.2) into the base environment
RUN conda install -c conda-forge -c bioconda 'snakemake=8' 'python=3.12' -y && \
    conda clean --all -y

WORKDIR /cadd-scripts

# Copy pipeline scripts, configs, source code, and pre-trained models.
# Large annotation and prescored data are mounted at runtime (see below).
COPY CADD.sh Snakefile ./
COPY config/ config/
COPY schemas/ schemas/
COPY src/ src/
COPY envs/ envs/
COPY data/models/ data/models/
COPY test/ test/

# Create mount point directories for annotation and prescored data.
# At runtime, bind-mount your local data into these paths:
#   -v /path/to/GRCh38_v1.7:/cadd-scripts/data/annotations/GRCh38_v1.7
#   -v /path/to/GRCh37_v1.7:/cadd-scripts/data/annotations/GRCh37_v1.7
#   -v /path/to/prescored_GRCh38:/cadd-scripts/data/prescored/GRCh38_v1.7
#   -v /path/to/prescored_GRCh37:/cadd-scripts/data/prescored/GRCh37_v1.7
RUN mkdir -p \
    data/annotations \
    data/prescored/GRCh38_v1.7/no_anno \
    data/prescored/GRCh38_v1.7/incl_anno \
    data/prescored/GRCh37_v1.7/no_anno \
    data/prescored/GRCh37_v1.7/incl_anno

# Required by Snakefile's envvars directive
ENV CADD=/cadd-scripts
ENV PATH="/cadd-scripts:$PATH"

# Pre-build all five conda environments. The main Snakefile cannot be used
# directly because the prescore checkpoint prevents snakemake from resolving
# the full DAG, causing downstream environments (vep, esm, regseq, mmsplice)
# to be skipped. A minimal temporary Snakefile is used instead, referencing
# each environment file directly without any checkpoints.
# Snakemake hashes environments by file content, so the paths written here
# produce the same hash keys as the main Snakefile at runtime.
RUN { \
    echo 'rule all:'; \
    echo '    input: ["done_minimal","done_esm","done_vep","done_regseq","done_mmsplice"]'; \
    echo ''; \
    echo 'rule env_minimal:'; \
    echo '    conda: "/cadd-scripts/envs/environment_minimal.yml"'; \
    echo '    output: temp("done_minimal")'; \
    echo '    shell: "touch {output}"'; \
    echo ''; \
    echo 'rule env_esm:'; \
    echo '    conda: "/cadd-scripts/envs/esm.yml"'; \
    echo '    output: temp("done_esm")'; \
    echo '    shell: "touch {output}"'; \
    echo ''; \
    echo 'rule env_vep:'; \
    echo '    conda: "/cadd-scripts/envs/vep.yml"'; \
    echo '    output: temp("done_vep")'; \
    echo '    shell: "touch {output}"'; \
    echo ''; \
    echo 'rule env_regseq:'; \
    echo '    conda: "/cadd-scripts/envs/regulatorySequence.yml"'; \
    echo '    output: temp("done_regseq")'; \
    echo '    shell: "touch {output}"'; \
    echo ''; \
    echo 'rule env_mmsplice:'; \
    echo '    conda: "/cadd-scripts/envs/mmsplice.yml"'; \
    echo '    output: temp("done_mmsplice")'; \
    echo '    shell: "touch {output}"'; \
    } > /tmp/build_envs.smk && \
    snakemake --software-deployment-method conda \
        --conda-create-envs-only \
        --conda-prefix /cadd-scripts/envs/conda \
        -s /tmp/build_envs.smk \
        -c 1 && \
    rm /tmp/build_envs.smk && \
    conda clean --all -y

# Patch mmsplice vcf_dataloader.py: drop GTF exon entries with missing
# transcript_id before pandas indexing to avoid:
#   ValueError: cannot index with vector containing NA / NaN values
RUN file=$(find /cadd-scripts/envs/conda -path "*/mmsplice/vcf_dataloader.py" | head -1) && \
    python3 -c "import sys; f=sys.argv[1]; t=open(f).read(); t=t.replace(\"        df_genes = df_genes.loc[df_exons['transcript_id']]\", \"        df_exons = df_exons.dropna(subset=['transcript_id'])\\n        df_genes = df_genes.loc[df_exons['transcript_id']]\"); open(f,'w').write(t)" "$file"

# Example run (use -m for conda-only mode since apptainer is unavailable inside a container):
#   docker run \
#     -v /data/GRCh38_v1.7:/cadd-scripts/data/annotations/GRCh38_v1.7 \
#     -v /data/prescored:/cadd-scripts/data/prescored/GRCh38_v1.7 \
#     -v /work:/work \
#     cadd-scripts /cadd-scripts/CADD.sh -m -g GRCh38 -o /work/output.tsv.gz /work/input.vcf
