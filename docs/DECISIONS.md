# Registro de decisiones

Qué se decidió, por qué, dónde está en el código y cómo se comprobó.
Es un índice: el razonamiento largo de cada decisión importante irá en
su ADR (`docs/adr/`) y el detalle de cada archivo en su ficha
(`docs/files/`). Los conceptos (BM25, IoU, recall…) están en
`docs/glossary.md`.

Las líneas marcadas con **[completar]** son datos que no salen del
código y que debes rellenar con tus propios experimentos
(`docs/experiments.md`) antes de la defensa.

Última revisión: 2026-12-05.

## Resultados de referencia

| Medida | Docs | Code |
|---|---|---|
| recall@1 | 55,0 % | 48,5 % |
| recall@3 | 76,0 % | 67,7 % |
| recall@5 | **84,0 %** (mínimo 80 %) | **78,8 %** (mínimo 50 %) |

- Chunks del índice: 29 381 (27 887 de Python + 1 494 de Markdown/texto).
- Construcción del índice: 18 s (límite del subject: 5 min).
- Búsqueda de 100 preguntas: menos de 1 s (límite: 90 s para 200).
- Respuesta con el modelo en CPU: unos 104 s por pregunta (abierto, ver
  la última sección).

## Decisiones

| # | Decisión | Por qué | Dónde |
|---|---|---|---|
| D01 | **Arquitectura en capas**: ingestión → chunking → índice → recuperación → generación → evaluación. `cli.py` solo conecta las piezas | Cada capa se puede probar y explicar por separado | `src/` |
| D02 | **Chunking según el tipo de archivo**: Python con `ast` (una función, función `async` o clase por chunk); Markdown y texto por encabezados | Una función o una sección es una unidad con sentido: la respuesta suele estar entera en ella | `chunkers/` |
| D03 | **Partir lo que supera `max_chunk_size`**: Python línea a línea; Markdown por frases, luego palabras, luego caracteres | El subject exige chunks de 2000 caracteres como máximo | `python_chunker.py`, `markdown_chunker.py` |
| D04 | **Fusionar chunks de menos de 100 caracteres** con el siguiente (si no se supera el máximo) | Un chunk diminuto casi no tiene información útil | `markdown_chunker.py` |
| D05 | **Solape de 200 caracteres** entre chunks consecutivos, solo en Markdown, nunca por encima del máximo | Evita perder una frase que cae justo en un corte | `markdown_chunker.py` |
| D06 | **Rangos exactos**: el último índice es *exclusivo* y el texto del chunk es `content[first:last]`. El offset de cada línea se calcula, no se arrastra | Un rango desplazado rompe la evaluación. El primer arreglo, con `+= 1`, dejó 22 desajustes de 26 855; calcular el offset real los dejó en 0 | `python_chunker.py` |
| D07 | **Recall@k como lo define el subject (VII.1.1)**: por pregunta, fracción de fuentes correctas encontradas en el top-k; una fuente cuenta si es el mismo archivo y el IoU de caracteres es ≥ 0,05; el resultado final es la media | Es lo que mide el evaluador de la entrega. *Sustituye a la versión antigua `hit_at_k` (acierto sí/no por pregunta), que daba 1 con una de dos fuentes encontradas y no coincidía con el subject* | `evaluator.py` |
| D08 | **BM25 con `bm25s`**, `k1 = 1.5`, `b = 0.5`, puntuaciones calculadas al indexar | Lo pide el subject. **[completar: por qué estos valores y qué medición los respalda]** | `indexer.py` |
| D09 | **Un solo tokenizador** para indexar y buscar: palabra completa + partes de `snake_case` y `camelCase` + *stemming* en inglés | Si indexador y buscador tokenizaran distinto, no coincidirían. Las partes permiten que "lora" encuentre `enable_lora`. **[completar: mejora medida]** | `tokenizer.py` |
| D10 | **El texto indexado lleva delante la ruta del archivo** (`ruta + "\n" + chunk`) | Los nombres de archivo y carpeta son pistas fuertes. **[completar: mejora medida]** | `indexer.py` |
| D11 | **Recuperación**: se descartan resultados con puntuación 0, `k` se recorta al número de chunks, y una consulta vacía o sin términos devuelve lista vacía | `bm25s` rellena con documentos de puntuación 0 y falla si `k` es mayor que el corpus. "Sin resultados" es una respuesta válida | `retriever.py` |
| D12 | **Generador `Qwen/Qwen3-0.6B`** (el del subject), salida determinista (`do_sample=False`), sin modo de razonamiento (`enable_thinking=False`) | Mismas respuestas en cada ejecución y menos tiempo en CPU | `generator.py` |
| D13 | **Límites del prompt**: 3000 tokens de contexto y 200 de respuesta; las fuentes entran por orden de BM25 (la mejor primero); la primera se recorta si por sí sola no cabe | El modelo es pequeño y el contexto largo es lento. El orden lo da el recuperador, el modelo no puntúa fuentes | `generator.py` |
| D14 | **Prompt de sistema con anclaje**: responder solo con el contexto; sin fuentes se devuelve un mensaje fijo y **no se carga el modelo** | Respuestas fundamentadas y sin coste cuando no hay nada que responder | `generator.py`, `cli.py` |
| D15 | **Errores**: excepción propia `RagError`; las capas bajas la lanzan con `raise … from error`; **un único `except` general en `__main__.py`** (error esperado → `Error: …`, `Ctrl+C` → código 130, imprevisto → `Unexpected error: …`). `try/except` solo donde entra algo externo, con excepciones concretas | Nunca un traceback al usuario y ningún error silenciado en las funciones internas | `errors.py`, `__main__.py` |
| D16 | **Validar todo lo que llega de fuera**: Fire convierte `42` en `int`, así que `question` se pasa a `str` y `k`, `max_chunk_size` se comprueban con `isinstance` | Fallos reales encontrados: `search 42`, `answer "1"`, `--max_chunk_size abc`, falta de `k` en el modelo | `cli.py`, `retriever.py`, `ingestion.py` |
| D17 | **Lectura y validación de JSON centralizadas** en `loading.py`, con Pydantic; cualquier fallo se convierte en `RagError` | Un archivo roto o con otra estructura da un mensaje claro | `loading.py` |
| D18 | **Python Fire** para la CLI: cada método público es un comando y los parámetros de `__init__` son opciones previas (`--index_path=… search …`) | Es lo que pide el subject | `cli.py` |
| D19 | **Tipado estricto** con las flags del subject (`mypy`) y `flake8`. `TypedDict` para los fragmentos; `Any` para `tokenizer` y `model` de `transformers` por sus tipos incompletos | Se exige que `make lint` pase | todo `src/` |
| D20 | **Solo la parte obligatoria**: sin bonus | Se prefirió entregar y defender bien lo esencial | — |

## Historial de cambios importantes

| Fecha | Cambio | Motivo |
|---|---|---|
| 2026-12-04 | `hit_at_k` sustituido por recall por pregunta (D07) | La versión antigua no coincidía con el subject |
| 2026-12-04 | `python_chunker`: offsets calculados por línea (D06) | 3 203 chunks desplazados (≈12 %) con el offset arrastrado |
| 2026-12-04 | Errores de `answer`/`search`/`*_dataset` pasan a `RagError` (D15) | `print` + `return` salía con código 0 y por la salida estándar |
| 2026-12-05 | `async def` incluido en el chunker de Python (E8): 28 349 → 29 381 chunks; recall@5 sin cambios (code 78,8 %, docs 84,0 %) | Las funciones `async` de vLLM no eran chunks propios |

## Decisiones abiertas

| Tema | Estado |
|---|---|
| **`save_directory` por dataset**: `Answered` y `Unanswered` generan el mismo nombre de archivo y se pisan si se usa el directorio por defecto | Por decidir; hay que documentarlo en el README |
| **Tiempo de `answer_dataset`** (≈104 s por pregunta): medir cuánto es lectura del prompt y cuánto generación; probar de uno en uno `MAX_CONTEXT_TOKENS`, `k` y `MAX_NEW_TOKENS` | Por medir |
| **Mejora del prompt** ("copia comandos y opciones tal cual aparecen en el contexto") | Por medir |
| **Encabezados dentro de bloques de código** de los `.md`: una línea `# comentario` se interpreta como encabezado y parte el bloque | Posible experimento tras cerrar lo obligatorio |
| **Validar `k` antes del bucle** en `search_dataset` | Opcional; hoy falla en la primera pregunta |
