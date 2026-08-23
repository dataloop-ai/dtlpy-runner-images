ARG BCI_BASE_IMAGE=durjpd.artifactory.cec.lab.emc.com/common-docker-remote/bci/bci-base:16.1

# Stage: download shell utilities + git required by the FaaS agent runner script.
# bci-minimal has no zypper, so we download RPMs on a bci-base stage and install
# them with rpm in the final image.
FROM ${BCI_BASE_IMAGE} AS tools-prep
RUN zypper --non-interactive refresh && \
    zypper --non-interactive install -y --no-recommends findutils && \
    mkdir -p /tmp/tools && \
    zypper --non-interactive install --download-only --force -y --no-recommends \
        sed \
        gawk \
        grep \
        findutils \
        which \
        git \
        libcurl4 && \
    find /var/cache/zypp/packages/ -name '*.rpm' -exec cp -t /tmp/tools {} + 2>/dev/null || true

FROM gcr.io/viewo-g/dl-python:python3.13-bci-v1

ENV DL_PYTHON_EXECUTABLE=/usr/bin/python3.13
ENV PIP_NO_CACHE_DIR=1
ENV HOME=/tmp
ENV PATH="/tmp/.local/bin:${PATH}"
ENV PIP_BREAK_SYSTEM_PACKAGES=1

# Use Dell Artifactory PyPI mirror (avoids corporate proxy SSL interception)
ARG PIP_INDEX_URL=https://artifacts.dell.com/artifactory/api/pypi/python/simple
ARG PIP_TRUSTED_HOST=artifacts.dell.com
ENV PIP_INDEX_URL=${PIP_INDEX_URL}
ENV PIP_TRUSTED_HOST=${PIP_TRUSTED_HOST}

# SUSE BCI bci-minimal has zypper removed. The agent runner script needs sed/awk/grep
# and other shell utilities that are not in the minimal base image, so we install
# their RPMs (downloaded in the tools-prep stage) with rpm before running pip.

# Install shell utilities + git required by the FaaS agent runner script.
COPY --from=tools-prep /tmp/tools/ /tmp/tools/
RUN set -eu && \
    if ls /tmp/tools/*.rpm 1>/dev/null 2>&1; then \
        rpm -Uvh --replacepkgs --nodeps /tmp/tools/*.rpm; \
    else \
        echo "INFO: no utility RPMs to install"; \
    fi && \
    rm -rf /tmp/tools && \
    for tool in sed awk grep xargs find which git; do \
        command -v "$tool" >/dev/null || { echo "missing: $tool"; exit 1; }; \
    done

# Upgrade pip and wheel to CVE-patched versions before installing anything else.
RUN ${DL_PYTHON_EXECUTABLE} -m pip install --no-cache-dir --upgrade \
    'pip>=26.1.2' \
    'wheel>=0.46.2'

# All Python packages in one layer — lets pip resolve the full dependency graph once.
RUN ${DL_PYTHON_EXECUTABLE} -m pip install --no-cache-dir \
    # --- Web framework ---
    'fastapi' \
    'uvicorn[standard]' \
    'python-multipart' \
    # --- Core runner dependencies ---
    'numpy' \
    'scipy' \
    'scikit-image' \
    'scikit-learn>=1.7.0,<1.8' \
    'py3nvml==0.2.7' \
    'pika==1.3.2' \
    'opencv-python-headless>=4.13.0' \
    'nms==0.1.6' \
    'Pillow>=12.0.0' \
    'ffmpeg-python' \
    'tornado==6.5.7' \
    'psutil>=7.0.0' \
    'certifi>=2026.2.25' \
    'aiohttp>=3.13.0,<4' \
    'requests-toolbelt==1.0.0' \
    'requests>=2.32.0,<3' \
    'pandas>=2.2.0,<3' \
    'tabulate==0.10.0' \
    'tqdm>=4.67.0' \
    'PyJWT>=2.12.0' \
    'jinja2>=3.1.6,<4' \
    'prompt_toolkit>=3.0.50' \
    'dictdiffer>=0.9.0' \
    'pathspec>=1.0.0' \
    'filelock>=3.25.0' \
    'redis>=5.0.0,<6' \
    'pydantic>=2.12.0,<3' \
    'websocket-client==1.9.0' \
    # --- CV and ML inference ---
    'pycocotools' \
    'matplotlib' \
    'onnxruntime' \
    'onnx' \
    'faiss-cpu' \
    'transformers>=4.37.0' \
    'huggingface-hub' \
    # --- Video processing ---
    'imageio' \
    # --- Utilities ---
    'nest_asyncio' \
    'pyyaml>=5.3.1' \
    'openai' \
    'httpx' \
    'plotly' \
    'pyarrow' \
    # --- Donna v3 + Slack app ---
    'python-dotenv' \
    'aiosqlite' \
    'slack-bolt' \
    'langchain-core>=1.0.5' \
    'langchain-openai' \
    'json-repair' \
    'markdown-to-mrkdwn'

# grpcio: pre-install a binary wheel from Dell Artifactory before Block A so vertexai's
# transitive grpcio dep is already satisfied and pip won't try a source build.
RUN ${DL_PYTHON_EXECUTABLE} -m pip install --no-cache-dir --only-binary=grpcio 'grpcio'

# Block A: Dataloop / MCP + AI/LLM frameworks (no torch deps)
# --only-binary=grpcio: vertexai pulls grpcio transitively; versions <1.67 have no
# Python 3.13 wheel and fail to build from source (no c++ compiler in this image).
RUN ${DL_PYTHON_EXECUTABLE} -m pip install --no-cache-dir --only-binary=grpcio \
    'pydantic-settings>=2.0.0' \
    'mcp[cli]>=1.10.1' \
    'dtlpymcp' \
    'deepagents' \
    'fastmcp>=0.1.0' \
    'anthropic>=0.39.0' \
    'google-genai' \
    'vertexai' \
    'google-cloud-aiplatform>=1.133.0' \
    'langchain>=1.0.7' \
    'langchain-chroma' \
    'langchain-mcp-adapters' \
    'langchain-text-splitters>=0.0.1' \
    'langchain_community>=0.2.7' \
    'langchain_nvidia_ai_endpoints' \
    'langgraph>=1.0.3' \
    'langgraph-prebuilt>=1.0.4' \
    'langgraph-sdk>=0.2.9' \
    'langsmith' \
    'hume' \
    'elevenlabs' \
    'tavily-python' \
    'assemblyai'

# Block B: CV / ML (accelerate and easyocr omitted — both require torch which is not in this image)
RUN ${DL_PYTHON_EXECUTABLE} -m pip install --no-cache-dir \
    'mediapipe>=0.10.21' \
    'numba' \
    'datasets' \
    'chromadb>=0.4.0' \
    'hf_xet'

# Block C: Cloud storage + databases
RUN ${DL_PYTHON_EXECUTABLE} -m pip install --no-cache-dir \
    'boto3' \
    'botocore' \
    'azure-identity' \
    'azure-storage-blob' \
    'google-auth' \
    'google-cloud-billing' \
    'google-cloud-compute' \
    'google-cloud-container' \
    'google-cloud-monitoring' \
    'google-cloud-resource-manager' \
    'google-cloud-storage' \
    'google-cloud-vision' \
    'rasterio' \
    'pymongo' \
    'motor' \
    'duckdb' \
    'couchbase' \
    'singlestoredb' \
    'snowflake-connector-python' \
    'databricks-api' \
    'databricks-sdk' \
    'databricks-sql-connector'

# Block D: Document / data processing + audio
RUN ${DL_PYTHON_EXECUTABLE} -m pip install --no-cache-dir \
    'soundfile' \
    'PyMuPDF>=1.23.0' \
    'pymupdf-layout>=0.1.0' \
    'pymupdf4llm>=0.0.8' \
    'python-docx>=1.1.0' \
    'python-pptx>=0.6.21' \
    'openpyxl>=3.1.0' \
    'pydicom' \
    'unstructured>=0.10.0' \
    'markdownify' \
    'fastparquet' \
    'beautifulsoup4' \
    'ftfy' \
    'regex' \
    'shapely>=2.0.4' \
    'raillabel' \
    'rcsb-api>=1.2.0' \
    'qai-hub'

# Block E: Web / UI + utilities
RUN ${DL_PYTHON_EXECUTABLE} -m pip install --no-cache-dir \
    'gradio' \
    'seaborn' \
    'ipython>=8.0.0' \
    'jira' \
    'click' \
    'rich>=13.0.0' \
    'dash-bootstrap-components' \
    'dash_bootstrap_templates' \
    'aiofiles>=23.0.0' \
    'tenacity' \
    'networkx' \
    'gitpython>=3.1.0' \
    'textwrap3' \
    'typing-extensions>=4.13.1' \
    'protobuf>=5.29.6' \
    'websockets>=12.0' \
    'zipp>=3.19.1' \
    'setuptools' \
    'cython>=3.0.0'

# nltk from PyPI directly — Dell Artifactory mirror serves a corrupted wheel (hash mismatch).
# Trust both pypi.org (index) and files.pythonhosted.org (wheel downloads) to bypass
# the corporate proxy self-signed cert on both hosts.
RUN PIP_INDEX_URL=https://pypi.org/simple \
    PIP_TRUSTED_HOST="pypi.org files.pythonhosted.org" \
    ${DL_PYTHON_EXECUTABLE} -m pip install --no-cache-dir 'nltk>=3.8.0'

RUN ${DL_PYTHON_EXECUTABLE} -m pip install --no-cache-dir \
    # --- Testing and linting ---
    'pytest>=7.4.0' \
    'pytest-asyncio>=0.21.0' \
    'pytest-cov>=4.1.0' \
    'pytest-mock>=3.11.1' \
    'black>=23.0.0' \
    'flake8>=6.0.0' \
    'mypy>=1.0.0' \
    'ruff>=0.1.0'

# Make /tmp accessible: existing files (chmod) + future files (ACL is not available
# in bci-minimal because setfacl/acl is not installed, but 777 suffices for runner needs)
RUN chmod -R 777 /tmp && \
    chmod 1777 /tmp

# Remove test private keys/certs shipped by future and tornado packages (Twistlock flag)
RUN find /usr/lib/python3.13/site-packages/future/backports/test -name '*.pem' -delete 2>/dev/null; \
    find /usr/lib/python3.13/site-packages/tornado/test -name '*.key' -delete 2>/dev/null; \
    find /usr/local/lib/python3.13/site-packages/future/backports/test -name '*.pem' -delete 2>/dev/null; \
    find /usr/local/lib/python3.13/site-packages/tornado/test -name '*.key' -delete 2>/dev/null; \
    true

# Dell Artifactory mirror is only reachable at build time. Reset pip to public PyPI
# so the FaaS agent's runtime installs can resolve dependencies from the internet.
ENV PIP_INDEX_URL=https://pypi.org/simple
ENV PIP_TRUSTED_HOST=pypi.org

# CIS 4.1: default non-root user (runner overrides via securityContext.runAsUser)
USER 1000

# docker build --platform linux/amd64 --pull --no-cache -f 'dockerfiles/cpu/python3.13/cpu.python3.13.full.bci.Dockerfile' -t 'cpu-python3.13-full-bci:latest' .
# docker tag cpu-python3.13-full-bci:latest hub.dataloop.ai/dtlpy-runner-images/cpu:python3.13_full_bci
# docker push hub.dataloop.ai/dtlpy-runner-images/cpu:python3.13_full_bci
