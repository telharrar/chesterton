Reading large files through `chunks()` in `{src}/io/chunks.py` is slower than it should
be, and profiling shows the reads themselves are the cost. Make it read faster.
