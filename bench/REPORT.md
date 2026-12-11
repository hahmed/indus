# Benchmark report

Generated 2026-12-11 16:37 on Apple M3 Pro, macOS 27.0.1. Best of 5 runs. ruby 4.0.9 (2026-10-23 revision 3e93b23afc) +PRISM [arm64-darwin25]. spinel 2026.11.29+228 (7ad646cfa) [apple clang 21.0.0 (cc)]. go version go1.19.8 linux/arm64, rustc 1.99.1 (58cf8f9c3 2026-10-13).

**Read the columns separately.** `compile` is source→executable. `cold` is launch→exit of the whole process (for CRuby/YJIT that is the interpreter, with JIT warm-up inside). `rss` is peak resident memory of that run. CRuby, YJIT and Spinel ran on the macOS host; Indus, Go and Rust ran as Linux binaries in one container on the same cores (see bench/report.rb for why). Go and Rust ports are in bench/ports and follow the Ruby program's allocation pattern and 64-bit integer semantics; no fast-math.

## cold

| bench | cruby | yjit | spinel | indus | go | rust |
|---|---|---|---|---|---|---|
| fib | 299.3 ms | 78.4 ms | 29.0 ms | 20.3 ms | 17.9 ms | 14.6 ms |
| binary_trees | 29.5 ms | 22.5 ms | 14.1 ms | 1.2 ms | 3.2 ms | 2.6 ms |
| nbody | 17.8 ms | 19.9 ms | 10.5 ms | 0.5 ms | 1.4 ms | 0.7 ms |
| shapes | 408.8 ms | 438.5 ms | 30.3 ms | 14.0 ms | 25.4 ms | 25.2 ms |
| str_build | 69.9 ms | 64.5 ms | 22.2 ms | 6.8 ms | 42.2 ms | 13.2 ms |
| wordfreq | 18.7 ms | 16.7 ms | 8.6 ms | 0.8 ms | 1.6 ms | 1.1 ms |
| server | 126.9 ms | 99.7 ms | 37.8 ms | 12.3 ms | 29.6 ms | 14.4 ms |
| range_each | 10957.1 ms | 8391.7 ms | 297.4 ms | 170.6 ms | 282.1 ms | 181.5 ms |

## compile

| bench | cruby | yjit | spinel | indus | go | rust |
|---|---|---|---|---|---|---|
| fib | – | – | 860.1 ms | 1091.8 ms | 329.0 ms | 560.0 ms |
| binary_trees | – | – | 400.9 ms | 1058.6 ms | 85.0 ms | 219.0 ms |
| nbody | – | – | 633.1 ms | 1178.1 ms | 81.0 ms | 177.0 ms |
| shapes | – | – | 504.0 ms | 1102.5 ms | 80.0 ms | 193.0 ms |
| str_build | – | – | 414.3 ms | 1069.8 ms | 81.0 ms | 167.0 ms |
| wordfreq | – | – | 369.0 ms | 1138.9 ms | 79.0 ms | 276.0 ms |
| server | – | – | 454.7 ms | 1036.7 ms | 97.0 ms | 214.0 ms |
| range_each | – | – | 284.9 ms | 1165.6 ms | 91.0 ms | 165.0 ms |

## rss

| bench | cruby | yjit | spinel | indus | go | rust |
|---|---|---|---|---|---|---|
| fib | – | – | – | 400 | 1480 | 1412 |
| binary_trees | – | – | – | 428 | 3656 | 1672 |
| nbody | – | – | – | 428 | 1328 | 1420 |
| shapes | – | – | – | 428 | 1612 | 1560 |
| str_build | – | – | – | 332 | 8808 | 1436 |
| wordfreq | – | – | – | 512 | 1760 | 1652 |
| server | – | – | – | 6144 | 6984 | 1564 |
| range_each | – | – | – | 328 | 1452 | 1476 |

## correctness

| bench | cruby | yjit | spinel | indus | go | rust |
|---|---|---|---|---|---|---|
| fib | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| binary_trees | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| nbody | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| shapes | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| str_build | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| wordfreq | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| server | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| range_each | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |

Indus memory tiers and collector: `HEAP=1 bin/indus bench/<b>.rb` reports heap use and collections (not part of this table).
