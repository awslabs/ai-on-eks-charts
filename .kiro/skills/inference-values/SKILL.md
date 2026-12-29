---
name: inference-values
description: Use when adding or editing an inference-charts Helm values preset for a serving runtime such as vLLM, SGLang, Diffusers, NVIDIA NIM, or decision models (values-decision- presets), or its S3 model-copy companion.
---

# Add a Model Values File to inference-charts

Read the [contribution checklist](../../../CONTRIBUTING.md#contributing-via-pull-requests) before editing. Adding a preset with existing supported values does not require a schema change. If the change introduces a value the schema constrains, update the schema in the same PR. Update the catalog only when adding or changing a preferred starter reference.

## File Naming

Put new serving presets under `charts/inference-charts/models/<runtime>/<model-type>/`, with `autoregressive` or `diffusion` as the model type. Keep existing preset paths stable; the paths may already be used in deploy commands. S3 model-copy companions are not serving presets.

Use `values-<model-name>-<framework>.yaml` for ordinary model presets and `values-decision-<model-name>[-<server>].yaml` for decision-model presets, all kebab-case:

- Model name: lowercase, dots dropped or kept per existing precedent (`llama-32-1b`, `qwen3-1.7b`, `glm-5-2`), parameter count included when the family has multiple sizes (`llama-3-70b`).
- Framework suffix: `vllm`, `sglang`, `ray-vllm`, `lws-vllm`, `triton-vllm`, `aibrix`, `diffusers`, `nim-container`, `nim-operator-cache`, `nim-operator-service`. Neuron variants append `-neuron` (`values-llama-31-8b-vllm-neuron.yaml`).
- S3 staging companions are prefixed `values-s3-copy-` (`values-s3-copy-glm-5-2.yaml`).
- Decision models use the `values-decision-` prefix to group their files. Drop the suffix when the server matches the model family (`values-decision-strands-decider-2b.yaml`); otherwise keep the server suffix (`values-decision-rune-26b-a4b-v3-surogate.yaml`, `values-decision-gemma-4-31b-it-vllm.yaml`, `values-decision-d1-3b-vllm.yaml`).
- The `decision-` prefix classifies the file. Use the model/server portion for `inference.serviceName` and the Helm release name, e.g. `strands-decider-2b` or `d1-3b-vllm`.
- Decision presets inherit labels, deployment settings and health probes
  from `decisionModel` in `values.yaml`, plus the existing namespace, replica and GPU defaults.
  Keep only model-specific overrides in the preset. When replacing an inherited HTTP probe with
  a TCP probe, set `httpGet: null`. Leave the RuntimeClass unset for EKS Auto Mode.
  Set `inference.modelServer.deployment.runtimeClassName` when the deployment requires a named RuntimeClass.

## Choose a Framework

| Situation                                                     | framework                                | Template used                                       |
| ------------------------------------------------------------- | ---------------------------------------- | --------------------------------------------------- |
| Model fits one node, standard serving                         | `vllm`                                   | `vllm-deployment.yaml`                              |
| SGLang on GPU for text or image generation                     | `sglang`                                 | `sglang-deployment.yaml`                            |
| Needs Ray autoscaling / GCS HA                                | `ray-vllm`                               | `ray-vllm-deployment.yaml`                          |
| Model spans MULTIPLE nodes (weights > single-node GPU memory) | `lws-vllm`                               | `lws-deployment.yaml`                               |
| Triton front-end required                                     | `triton-vllm`                            | `triton-vllm-deployment.yaml`                       |
| AIBrix runtime                                                | `aibrix`                                 | `vllm-deployment.yaml` (adds `--served-model-name`) |
| Image generation                                              | `diffusers`                              | `diffusers-deployment.yaml`                         |
| Decision model on Strands Decider                            | `strands-decider`                        | `decision-model-deployment.yaml`                    |
| Decision model on Surogate or stock vLLM                     | `surogate` / `decision-vllm`           | `decision-model-deployment.yaml`                    |
| NVIDIA NIM                                                    | `nim-container` / NIM operator values    | `nim-*.yaml`                                        |
| Trainium/Inferentia                                           | any vllm variant + `accelerator: neuron` | same, neuron resources                              |

## The modelParameters Contract (most common mistake)

For runtimes using `inference-charts.modelParameters` in `templates/_helpers.tpl`, camelCase keys become CLI flags. SGLang renders its own arguments; set `modelParameters.modelType: diffusion` for image generation. Diffusers uses `modelParameters.pipeline` rather than `vllm serve` flags. Check the selected runtime's template and schema.

- Every key is kebab-cased into a flag: `maxModelLen: 131072` → `--max-model-len 131072`.
- Booleans render as bare flags: `enablePrefixCaching: true` → `--enable-prefix-caching`; `false` omits the flag entirely.
- Do NOT write raw CLI strings or `args:` overrides — always go through `modelParameters`.
- If `tensorParallelSize` is omitted, the chart defaults it to the pod's GPU request (or 2× neuron cores). Set it explicitly for clarity on multi-GPU nodes.
- Multi-node (`lws-vllm`): set both `pipelineParallelSize` (number of nodes) and `tensorParallelSize` (GPUs per node). See `values-qwen-3-coder-480b-a35b-instruct-lws-vllm.yaml` (PP=4, TP=8).

Common parameters for tool-calling / agentic models:

```yaml
modelParameters:
  maxModelLen: 131072 # model context window
  tensorParallelSize: 8 # GPUs per node
  gpuMemoryUtilization: 0.92
  enablePrefixCaching: true # big win for multi-turn tool loops
  enableAutoToolChoice: true
  toolCallParser: <parser> # see parser table below
  reasoningParser: <parser> # only for reasoning models
```

### Tool-call parser quick reference (verify against the pinned vLLM version)

| Model family       | `toolCallParser` |
| ------------------ | ---------------- |
| GLM-4.5/4.6/4.7    | `glm45`          |
| GLM-5.x            | `glm47`          |
| Kimi K2/K3         | `kimi_k2`        |
| DeepSeek V3.x / R1 | `deepseek_v31`   |
| Qwen 2.5/3         | `hermes`         |
| Llama 3.1/3.3/4    | `llama3_json`    |
| Mistral family     | `mistral`        |

Parser names change between vLLM releases — confirm with `vllm serve --help` in the pinned image tag before submitting.

## Sizing and Instance Selection

1. Estimate weights: `params × bytes-per-param × 1.2 overhead` (FP8 = 1 byte, BF16 = 2 bytes).
2. Fit against per-node GPU memory: g6e.48xlarge = 8× L40S (384 GB), p5.48xlarge = 8× H100 (640 GB), p5en.48xlarge = 8× H200 (1128 GB).
3. Prefer the CHEAPEST instance the model fits on with KV-cache headroom (~20%+ beyond weights). Don't put a 13B model on a P-family node.
4. If it doesn't fit one node → `lws-vllm` with `pipelineParallelSize` = node count.
5. Pin `instanceType` under `deployment:` when the model needs an exact size. Decision presets can instead
   use `instanceFamily` for flexible sizing across Karpenter and EKS Auto Mode. Avoid specifying both:
   `instanceType` takes precedence. Extra required `nodeAffinity` terms are combined with the family.

## Image

For vLLM GPU presets, use the AWS vLLM Deep Learning Container with an explicit tag (never `latest`). For other runtimes, start with a matching published preset and verify the image against the runtime and hardware:

```yaml
image:
  repository: public.ecr.aws/deep-learning-containers/vllm
  tag: 0.10.2-gpu-py312-ec2 # match tag used by sibling values files
```

Check the model's minimum vLLM version (new architectures land in specific releases) against the DLC tag.

## Large Models: S3 Model Copy

For weights over ~100 GB, add a companion `values-s3-copy-<model>.yaml` using the `s3ModelCopy` block (see `values-s3-copy-glm-5-2.yaml`) so pods pull from S3 instead of re-downloading from HF Hub on every scale-out. Set `requireLocalNvme: true` and `storageSize` ≥ `fileWorkers × largest-shard-GB`.

## Validation Checklist (run all before PR)

```bash
# From the repository root; substitute the preset being edited.
preset=charts/inference-charts/models/sglang/diffusion/values-z-image-turbo-sglang.yaml
helm lint charts/inference-charts -f "$preset"
helm template test charts/inference-charts -f "$preset" > /tmp/inference-preset.yaml
```

Verify in the rendered output:

- [ ] The selected runtime's workload and Service (or operator resource) rendered as expected.
- [ ] Runtime settings reached the intended destination: `vllm serve` flags, SGLang `command` and `args`, or Diffusers `MODEL` and `PIPELINE` environment values.
- [ ] Where applicable, tensor/pipeline parallelism matches the hardware and parser names are valid for the pinned image.
- [ ] If the preset pins an instance, the corresponding `nodeSelector` rendered.
- [ ] Decision `instanceFamily` renders both label alternatives.
- [ ] GPU requests == limits
- [ ] `serviceName` is kebab-case and matches the model/server portion of the file name, excluding `values-` or `values-decision-` and `.yaml`

Then update `charts/inference-charts/README.md` — add the model under **Supported Models** in the correct section (Language / Decision / Diffusion / NIM / Neuron), alphabetized with the existing entries.

## PR Conventions

- One model (or one model + its s3-copy companion) per PR.
- Title: `feat: add <Model> <framework> values` (see merged PRs #12, #8 for precedent).
- Include the relevant rendered runtime command or configuration in the PR description as proof of validation.
- Real deployment evidence (pod logs, benchmark) strengthens the PR but a clean `helm template` render is the minimum bar.
