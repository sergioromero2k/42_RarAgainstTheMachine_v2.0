# Instalación y pruebas desde cero

Guía para dejar el proyecto funcionando en un equipo nuevo y comprobarlo
como lo haría un evaluador. Ejecuta todo desde la raíz del proyecto
(donde está `.git`).

## 1. Instalar uv

```
curl -LsSf https://astral.sh/uv/install.sh | sh
source "$HOME/.local/bin/env"
uv --version
```

Si no tienes `curl` o la red lo bloquea, usa pip:

```
python3 -m pip install --user uv
export PATH="$HOME/.local/bin:$PATH"
uv --version
```

## 2. Preparar los datos

Descarga desde la intra `vllm-0.10.1.zip` y `datasets_public.zip` y
déjalos en la raíz del proyecto. Luego:

```
mkdir -p data/raw data/datasets
unzip -qo vllm-0.10.1.zip -d data/raw
unzip -qo datasets_public.zip -d data/datasets
mv data/datasets/public/* data/datasets/
rmdir data/datasets/public
rm -f vllm-0.10.1.zip datasets_public.zip moulinette.zip
```

Comprueba la estructura:

```
ls data/raw/vllm-0.10.1
ls data/datasets/AnsweredQuestions data/datasets/UnansweredQuestions
```

Debe haber `data/raw/vllm-0.10.1/`, `data/datasets/AnsweredQuestions/`
y `data/datasets/UnansweredQuestions/` (cada una con
`dataset_code_public.json` y `dataset_docs_public.json`).
`data/` está en `.gitignore`: no se sube a git.

## 3. Primera ejecución con tu cuenta

```
make install
uv run python -m src index
uv run python -m src search "How do I enable LoRA in vLLM?" --k 3
uv run python -m src answer "How do I enable LoRA in vLLM?" --k 3
```

- `make install` crea el entorno e instala las dependencias (`uv sync`).
- `index` construye el índice y lo guarda en `data/processed/`.
  Debe terminar con "Ingestion complete! Indices saved under
  data/processed/". Tarda unos 15 s.
- `search` imprime las fuentes recuperadas (`ruta [inicio:fin]`).
- `answer` devuelve un JSON con la respuesta del modelo. Es lento en CPU
  (de 40 s a más de 2 min por pregunta).

Para el resto de comandos (`search_dataset`, `evaluate`,
`answer_dataset`) mira "Example usage" en el README.

## 4. Pruebas estilo evaluador

```
bash docs/evaluator.sh 2>&1 | tee resultado.txt
```

Opcional: `FULL_ANSWERS=1` responde las 100 preguntas de docs (cerca
de 1 hora). Sin eso responde 2.

Qué hace el script. Clona lo que está **commiteado** en una carpeta
temporal y lo prueba allí, sin tocar tu carpeta de trabajo:

| Paso | Qué comprueba |
|---|---|
| 0. Herramientas | git, make, python3 y uv instalados |
| 1. Repo | archivos obligatorios, sin `data/` en git, sin archivos de más de 1 MB, sin import de la moulinette, Python 3.10+, primera línea y 10 secciones del README |
| 2. Clon e instalación | `git clone` y `make install` desde cero |
| 3. Lint | `make lint` (flake8 y mypy) |
| 4. Makefile | existen install, run, debug, lint y clean |
| 5. Índice | tarda menos de 300 s, mensaje "Ingestion complete", ningún chunk de más de 2000 caracteres, rutas que empiezan por `data/raw/vllm-0.10.1/` |
| 6. Búsqueda y recall | `search_dataset` en menos de 90 s, JSON válido, recall@5 de al menos 80 % en docs y 50 % en código |
| 7. Comandos sueltos | `search` y `answer` con una pregunta real |
| 8. answer_dataset | respuestas no vacías y JSON válido |
| 9. Casos raros | 21 entradas erróneas: nunca sale un Traceback y el código de salida es el correcto |

Al final imprime `passed=… failed=… warnings=…`. Lo esperado es
`failed=0`. Un `WARN` de cambios sin commitear es normal si has
tocado algo: el script solo prueba lo commiteado.

## Si algo falla

- `uv: orden no encontrada`: repite el paso 1 y abre una terminal nueva.
- `data/raw or data/datasets not found`: repite el paso 2.
- `search_dataset` o `recall` fallan: revisa que los JSON estén en
  `data/datasets/AnsweredQuestions` y `UnansweredQuestions`, no dentro
  de `public/`.