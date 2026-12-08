*This project has been created as part of the 42 curriculum by serromer.*

# RAG against the machine

## Description

A RAG system that answers questions about the vLLM repository (v0.10.1).
It indexes the Python, Markdown and text files with BM25, retrieves the
most relevant fragments for a question (file path + character range) and
answers with a small local model (`Qwen/Qwen3-0.6B`, CPU) that only sees
those fragments. Retrieval is measured with recall@k.

## Instructions

Requirements: Python 3.10+, [uv](https://docs.astral.sh/uv/), the vLLM
repository in `data/raw/vllm-0.10.1` and the datasets in
`data/datasets/`. The model is downloaded from Hugging Face the first
time `answer` runs.

```bash
make install    # uv sync
make run        # uv run python -m src
make debug      # same, under pdb
make lint       # flake8 + mypy (subject flags)
make clean      # remove caches
```

Commands (`uv run python -m src <command>`):

- `index --max_chunk_size 2000`
- `search "<query>" --k 10`
- `search_dataset --dataset_path <file> --k 10 --save_directory <dir>`
- `answer "<query>" --k 5`
- `answer_dataset --student_search_results_path <file> --save_directory <dir>`
- `evaluate --student_search_results_path <file> --dataset_path <file> --k 10`

## Resources

- BM25S: https://arxiv.org/abs/2407.03618 (the `bm25s` library)
- Lewis et al., *Retrieval-Augmented Generation*: https://arxiv.org/abs/2005.11401
- Qwen3-0.6B: https://huggingface.co/Qwen/Qwen3-0.6B
- Docs of Python `ast`, Pydantic, Python Fire and uv

**AI usage.** I used Claude as a tutor and reviewer: to explain concepts
(BM25, recall@k, IoU), to review each file one at a time (type errors,
error handling, edge cases) and to help draft the documentation. The
first draft of `src/generator.py` came from AI; I then went through it
line by line, hardened it and tested it. I ran and checked every change
myself and can explain each file.

## System architecture

```
data/raw ─► Ingestion ─► Chunkers ─► Indexer ─► data/processed
                                                    │
question ─► Tokenizer ─► Retriever ◄────────────────┘
                              │
                              ▼
                  Generator (Qwen3-0.6B) ─► answer
```

`cli.py` exposes the commands with Python Fire and connects the stages;
`ingestion.py` reads the files and calls the right chunker;
`indexer.py` and `retriever.py` build and query the BM25 index;
`generator.py` builds the prompt and generates the answer;
`evaluator.py` computes recall@k; `models.py` holds the Pydantic models.

## Chunking strategy

No chunk is longer than `--max_chunk_size` (2000).

- **Python:** parsed with `ast`; every function and class is a chunk. If
  it is too long it is split line by line.
- **Markdown / text:** cut at headings; long sections are split by
  sentences, then words, then characters. Chunks under 100 characters
  are merged with the next one, and each chunk overlaps the previous one
  by up to 200 characters.

Each chunk is a file path and a `[first, last)` range (last index
excluded). The repository gives 29,381 chunks. Only `.py`, `.md` and
`.txt` files are indexed, and Python code outside any function or class
is not.

## Retrieval method

BM25 with `bm25s` (`k1 = 1.5`, `b = 0.5`). The same tokenizer is used for
indexing and searching: lowercase, whole words plus the parts of
`snake_case` and `camelCase` names, and English stemming. The file path
is indexed together with each chunk. Results with score 0 are dropped.
For answering, the best chunks go into the prompt, best first, up to
1500 tokens; the model is told to answer only from them. With no
results it answers with a fixed message and the model is not loaded.

## Performance analysis

| Dataset | recall@1 | recall@3 | recall@5 | Required |
|---|---|---|---|---|
| Docs | 55.0 % | 76.0 % | 84.0 % | 80 % |
| Code | 48.5 % | 67.7 % | 78.8 % | 50 % |

Indexing takes about 18 s (limit 5 min) and searching 100 questions takes
under 1 s (limit 90 s for 200). Answering is the slow part: about 40 s
per question on CPU.

## Design decisions

- Expected failures raise `RagError`; the only general `except` is in
  `src/__main__.py`, so the user sees `Error: ...` and never a traceback.
- Inputs are validated at the boundary: Fire turns `42` into an `int`, so
  questions are converted to `str` and `k` and `max_chunk_size` are
  checked.
- JSON inputs are loaded and validated in one place (`loading.py`).
- One tokenizer for indexing and searching.
- Code passes `flake8` and `mypy` with the flags of the subject.

More detail in `docs/DECISIONS.md`.

## Challenges faced

- **Wrong character ranges:** after splitting a long function, the next
  chunk started one character early (about 12 % of the Python chunks).
  Offsets are now computed from the real start of each line.
- **Fire argument conversion:** `search 42` crashed; questions are now
  converted to text.
- **Silent Pydantic behavior:** an unknown or missing field is ignored,
  which hid a missing `k` in one model.
- **`bm25s` details:** `k` must be passed by keyword, it returns
  zero-score documents as filler, and it fails if `k` is larger than the
  corpus.
- **Recall definition:** my first version counted a question as solved if
  any source was found; the subject averages the share of sources found.
- **Slow answers on CPU:** short contexts and answers, and the model is
  loaded only when needed.

## Example usage

```bash
uv run python -m src index --max_chunk_size 2000
# Ingestion complete! Indices saved under data/processed/

uv run python -m src search "How do I enable LoRA?" --k 3
# data/raw/vllm-0.10.1/docs/features/lora.md [1950:3796]
# data/raw/vllm-0.10.1/vllm/config/__init__.py [104095:106083]
# data/raw/vllm-0.10.1/docs/features/lora.md [0:1950]

uv run python -m src search_dataset \
    --dataset_path data/datasets/AnsweredQuestions/dataset_docs_public.json \
    --k 10 \
    --save_directory data/output/search_results/AnsweredQuestions

uv run python -m src evaluate \
    --student_search_results_path data/output/search_results/AnsweredQuestions/dataset_docs_public.json \
    --dataset_path data/datasets/AnsweredQuestions/dataset_docs_public.json \
    --k 5
# recall@5: 84.0%

uv run python -m src answer "How do I enable LoRA in vLLM?" --k 5

# Code dataset (second corpus, threshold 50 %)
uv run python -m src search_dataset \
    --dataset_path data/datasets/AnsweredQuestions/dataset_code_public.json \
    --k 10 \
    --save_directory data/output/search_results/AnsweredQuestions

uv run python -m src evaluate \
    --student_search_results_path data/output/search_results/AnsweredQuestions/dataset_code_public.json \
    --dataset_path data/datasets/AnsweredQuestions/dataset_code_public.json \
    --k 5
# recall@5: 78.8%

# Several values of k (recall grows with k)
uv run python -m src evaluate ... --k 1
uv run python -m src evaluate ... --k 3

# Answers for a whole dataset (slow: about 40 s to 2 min per question)
uv run python -m src answer_dataset \
    --student_search_results_path data/output/search_results/AnsweredQuestions/dataset_docs_public.json \
    --save_directory data/output/search_results_and_answer/AnsweredQuestions

# Chunk size smaller than the default
uv run python -m src index --max_chunk_size 1000

# Index in another folder
uv run python -m src --index_path=data/other_index index
uv run python -m src --index_path=data/other_index search "How do I enable LoRA?" --k 3

# Errors handled without a traceback
uv run python -m src search "x" --k 0
# Error: k must be an integer >= 1
uv run python -m src search "x"          # without index
# Error: No index found in data/processed. Run the index command first.

# Repository rules
make install
make lint
make debug
make clean
```
## Running without uv

### Option A: reuse the environment created by `make install`
```
source .venv/bin/activate
python3 -m src index
python3 -m src search "How do I enable LoRA?" --k 3
```

### Option B: plain Python, no uv at all
```
python3 -m venv .venv
source .venv/bin/activate
pip install bm25s PyStemmer transformers torch pydantic fire tqdm
python3 -m src index
python3 -m src search "How do I enable LoRA?" --k 3
python3 -m src answer "How do I enable LoRA in vLLM?" --k 3
```

## Bonus

Not implemented. This submission covers the mandatory part only.