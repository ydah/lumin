# Benchmarks

Run the persistent benchmark against a substantial Ruby checkout. For example,
after cloning Rails outside this repository:

```sh
bundle exec ruby benchmark/lumin_bench.rb ../rails
```

The script measures 1, 4, and 8 workers, followed by cold- and warm-cache
runs. Set `RUBOCOP=1` to compare the same files against the two equivalent
RuboCop rules. Set `VERIFY=1` to enforce the v0.1 performance gates: at least
5x serial throughput with eight available cores, a warm-cache duration below
one tenth of the cold run, and at least 10x RuboCop throughput.

## Recorded result

Measured 2026-07-13 on an Apple M4 Pro with 12 available physical CPUs,
Ruby 4.0.0, Prism 1.9.0, and Rails commit
`d7150bfc0109b33165cec73f24b1cdf17b252566` (3,433 Ruby files):

| Mode | Time |
|---|---:|
| 1 worker | 1.026s |
| 4 workers | 0.336s |
| 8 workers | 0.204s |
| 12 workers | 0.195s |
| Cold cache | 1.708s |
| Warm cache, new Runner | 0.056s |
| RuboCop, same files and equivalent rules | 16.659s |

The measured 8-worker speedup was 5.03x, the persistent warm cache was 30.5x
faster than the cold run, and the all-core run was 85.26x faster than RuboCop.
