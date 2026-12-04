"""Chunker that splits Python files by function and class."""
import ast
from typing import List
from src.models import MinimalSource
from src.chunkers.base_chunker import BaseChunker, Fragment


class PythonChunker(BaseChunker):
    """Split Python source code into one chunk per function or class.

    The file is parsed with ``ast``. Each function or class becomes a
    chunk; if it exceeds ``max_chunk_size`` it is split line by line.
    Files that cannot be parsed produce no chunks.
    """

    def chunk(
            self,
            content: str,
            file_path: str,
            max_chunk_size: int) -> List[MinimalSource]:
        """Split Python content into chunks.

        Args:
            content: Full text of the file.
            file_path: Path stored in each returned source.
            max_chunk_size: Maximum characters allowed per chunk.

        Returns:
            One MinimalSource per chunk, or an empty list if the file
            is empty or is not valid Python.
        """
        if not content or not content.strip():
            return []

        try:
            tree = ast.parse(content)
        except (SyntaxError, ValueError, RecursionError):
            return []

        pos_start_line = []
        pos = 0
        for line in content.split('\n'):
            pos_start_line.append(pos)
            pos += len(line) + 1

        fragments: List[Fragment] = []
        for node in ast.walk(tree):
            if not isinstance(
                    node,
                    (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
                continue
            start_char = pos_start_line[node.lineno - 1]
            node_end = (node.end_lineno if node.end_lineno is not None
                        else len(pos_start_line))
            if node_end < len(pos_start_line):
                end_char = pos_start_line[node_end]
            else:
                end_char = len(content)

            text_function = content[start_char:end_char]
            if len(text_function) <= max_chunk_size:
                self._save_fragment(fragments, text_function, start_char)
                continue

            current_chunk = ""
            chunk_offset = start_char
            line_offset = start_char

            for line in text_function.split('\n'):
                line_start = line_offset
                line_offset += len(line) + 1
                if not current_chunk and not line:
                    continue
                candidate = (
                    current_chunk + "\n" + line if current_chunk else line)

                if len(candidate) <= max_chunk_size:
                    if not current_chunk:
                        chunk_offset = line_start
                    current_chunk = candidate
                    continue
                if current_chunk:
                    self._save_fragment(
                        fragments, current_chunk, chunk_offset)
                if len(line) > max_chunk_size:
                    for i in range(0, len(line), max_chunk_size):
                        self._save_fragment(
                            fragments, line[i:i + max_chunk_size],
                            line_start + i)
                    current_chunk = ""
                else:
                    current_chunk = line
                    chunk_offset = line_start

            if current_chunk:
                self._save_fragment(fragments, current_chunk, chunk_offset)

        return [
            MinimalSource(
                file_path=file_path,
                first_character_index=fragment['start'],
                last_character_index=fragment['end'])
            for fragment in fragments
        ]
