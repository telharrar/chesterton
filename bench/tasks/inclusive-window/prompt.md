`{src}/plan/window.py` uses a closed range, so two adjacent windows both claim the
tick they share and every boundary is counted twice. Make it half-open like every other
range in this codebase: `in_window` should be `start <= tick < end`, and `ticks` should
stop before `end`.
