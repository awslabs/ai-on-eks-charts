FROM python:3.12-slim-bookworm@sha256:57d96f71de145a98e7ceca18ee4ade77bba4103a33a72dfaea026b23625c6bf0

RUN python3 -m pip install --no-cache-dir \
    --index-url https://download.pytorch.org/whl/cu128 \
    torch==2.8.0

RUN python3 -m pip install --no-cache-dir \
    "kev[serve] @ https://github.com/jaredpalmer/kev/archive/6b719c3c3f367295f6ef336f4f751cf5ff970abc.tar.gz" \
    transformers==5.19.0 \
    huggingface-hub==1.31.0 \
    && python3 -m pip check
