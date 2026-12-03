"""Command-line interface of the RAG system."""

from src.chunkers.python_chunker import PythonChunker
from src.chunkers.markdown_chunker import MarkdownChunker
from src.models import MinimalSource, MinimalSearchResults
from src.generator import Generator, NO_ANSWER
from src.models import MinimalAnswer, StudentSearchResultsAndAnswer
from src.models import StudentSearchResults
from src.evaluator import evaluate_files
from src.errors import RagError
from src.loading import load_dataset, load_search_results
from typing import List
from src.indexer import Indexer
from src.ingestion import Ingestion
from src.retriever import Retriever
from pathlib import Path
from tqdm import tqdm
import uuid


MAX_CHUNK_SIZE = 2000


class RAGSystem:
    """Entry point exposing the pipeline commands through Python Fire."""

    def __init__(
            self, index_path: str = "data/processed",
            raw_data_path: str = "data/raw/vllm-0.10.1") -> None:
        """Configure the chunkers, the ingestion and the BM25 index paths."""

        self.chunkers = {
            ".py": PythonChunker(),
            ".md": MarkdownChunker(),
            ".txt": MarkdownChunker()
        }
        self.ingestion: Ingestion = Ingestion(self.chunkers, raw_data_path)
        self.index_path = index_path
        self.indexer: Indexer = Indexer(index_path)
        self.retriever: Retriever | None = None
        self.generator: Generator | None = None

    def index(self, max_chunk_size: int = MAX_CHUNK_SIZE) -> None:
        """Chunk the repository, build the BM25 index and save it."""
        chunks = self.ingestion.ingest(max_chunk_size)
        self.indexer.build_index(chunks)
        self.indexer.save()
        print(f"Ingestion complete! Indexed {len(chunks)} chunks "
              f"under {self.index_path}/")

    def _retrieve(self, question: str, k: int = 10) -> List[MinimalSource]:
        """Load the index on first use and return the top-k sources."""
        if self.retriever is None:
            self.indexer.load()
            self.retriever = Retriever(
                self.indexer.bm25_index, self.indexer.sources_metadata)
        return self.retriever.search(question, k)

    def search(self, question: str, k: int = 10) -> None:
        """Print the top-k sources for a question."""
        sources = self._retrieve(str(question), k)
        if not sources:
            print("No results found.")
            return
        for source in sources:
            print(f"{source.file_path} "
                  f"[{source.first_character_index}:"
                  f"{source.last_character_index}]")

    def _save(self, save_directory: str, name: str, content: str) -> Path:
        """Write content to save_directory/name and return the path."""
        out_file = Path(save_directory) / name
        try:
            out_file.parent.mkdir(parents=True, exist_ok=True)
            out_file.write_text(content, encoding="utf-8")
        except OSError as error:
            raise RagError(f"Cannot write {out_file}: {error}") from error
        return out_file

    def search_dataset(
            self,
            dataset_path: str,
            k: int = 10,
            save_directory: str = "data/output/search_results",
    ) -> None:
        """Search every question of a dataset and save the results."""
        dataset = load_dataset(dataset_path)
        results = []
        for question in tqdm(dataset.rag_questions):
            sources = self._retrieve(question.question, k)
            results.append(MinimalSearchResults(
                question_id=question.question_id,
                question=question.question,
                retrieved_sources=sources
            ))

        data = StudentSearchResults(search_results=results, k=k)
        out_file = self._save(
            save_directory, Path(dataset_path).name, data.model_dump_json())
        print(f"Saved student_search_results to {out_file}")

    def evaluate(self, student_search_results_path: str,
                 dataset_path: str, k: int = 10) -> None:
        """Print Recall@k for the given search results."""
        evaluate_files(student_search_results_path, dataset_path, k)

    def _get_generator(self) -> Generator:
        """Load the generation model on first use and reuse it afterwards."""
        if self.generator is None:
            self.generator = Generator()
        return self.generator

    def answer(self, question: str, k: int = 5) -> None:
        """Retrieve sources for a question and print the generated answer."""
        question = str(question)
        sources = self._retrieve(question, k)
        if sources:
            text = self._get_generator().answer(question, sources)
        else:
            text = NO_ANSWER
        result = MinimalAnswer(
            question_id=str(uuid.uuid4()),
            question=question,
            retrieved_sources=sources,
            answer=text,
        )
        print(result.model_dump_json(indent=2))

    def answer_dataset(
            self,
            student_search_results_path: str,
            save_directory: str = "data/output/search_results_and_answer",
    ) -> None:
        """Generate an answer for every question of a search results file."""
        results = load_search_results(student_search_results_path)
        generator = self._get_generator()
        answers = []
        for item in tqdm(results.search_results):
            answers.append(MinimalAnswer(
                question_id=item.question_id,
                question=item.question,
                retrieved_sources=item.retrieved_sources,
                answer=generator.answer(
                    item.question, item.retrieved_sources),
            ))

        data = StudentSearchResultsAndAnswer(
            search_results=answers, k=results.k)
        out_file = self._save(
            save_directory,
            Path(student_search_results_path).name,
            data.model_dump_json())
        print(f"Saved student_search_results_and_answer to {out_file}")
