# Optional patch: "keep latest turn" cache release

`rapidmlx-ctl`'s ⏸️ button works out of the box with **stock Rapid-MLX** by
falling back to `POST /v1/cache/clear` (nukes the whole prefix cache).

With the **retain patch** below it instead calls
`POST /v1/cache/retain?keep=1` — which releases **~90% of the prefix cache
while keeping the most recent conversation turn warm**, so your next
follow-up doesn't pay a full re-prefill.

> Why it matters on a personal Mac mini: you run inference *and* your
> desktop on the same 16 GB. Long chats grow the prefix cache until Metal
> active memory swallows half the machine. Full-clear reclaims it but your
> next prompt re-prefills from scratch. Retain gives you most of the VRAM
> back *and* keeps the current conversation snappy.

## Files to change (2)

### 1. `vllm_mlx/scheduler.py`

Add two methods to the scheduler class (right after
`evict_prefix_cache_under_pressure`):

```python
def evict_prefix_cache_except_latest(self, retain: int = 1) -> int:
    """Evict every prefix-cache entry EXCEPT the ``retain`` most-recently-used ones.

    Manual counterpart to ``evict_prefix_cache_under_pressure``: free most
    of the prefix cache while keeping the most recent turn(s) warm.
    Dispatch reuses ``_evict_one_prefix_cache_entry`` (the same
    variant-agnostic LRU evictor the pressure loop drives), so the
    memory-aware / trie / paged variants all get the exact same
    refcount- and index-safe eviction behaviour. For the paged variant
    the LRU order means the surviving ``retain`` entries are precisely
    the most recently accessed request tables — i.e. the last turn.

    Returns the number of entries evicted.
    """
    if retain < 0:
        retain = 0
    evicted = 0
    while True:
        current = self._prefix_cache_entry_count()
        if current <= retain:
            break
        if not self._evict_one_prefix_cache_entry():
            break
        evicted += 1
        if evicted > 100000:  # safety valve
            logger.warning("[pfx-retain] eviction loop runaway; stopping at %d", evicted)
            break
    if evicted:
        logger.info("[pfx-retain] evicted %d entries, kept %d (was %d)",
                    evicted, retain, evicted + retain)
    return evicted

def _prefix_cache_entry_count(self) -> int:
    """Total live entries across all enabled prefix-cache variants."""
    count = 0
    if hasattr(self, "_request_tables") and self._request_tables:
        count += len(self._request_tables)
    # add other variant entry lists here if you use them (e.g. trie nodes)
    return count
```

> `_prefix_cache_entry_count` covers `_request_tables` (the default
> `BlockAwarePrefixCache`). If you run a different variant, extend it with
> the matching entry-count source.

### 2. `vllm_mlx/routes/health.py`

Add this endpoint next to the existing `/v1/cache` admin routes:

```python
@admin_router.post("/v1/cache/retain")
async def retain_cache(keep: int = 1):
    """Evict all prefix-cache entries except the ``keep`` most-recent turns."""
    cfg = get_config()
    if cfg.engine is None:
        raise HTTPException(status_code=503, detail="Engine not loaded")
    scheduler = getattr(cfg.engine, "scheduler", None)
    if scheduler is None or not hasattr(scheduler, "evict_prefix_cache_except_latest"):
        raise HTTPException(status_code=501, detail="retain not supported by engine")
    evicted = scheduler.evict_prefix_cache_except_latest(retain=max(0, keep))
    gc.collect()
    return {
        "status": "ok",
        "message": f"Prefix cache trimmed to {max(0, keep)} turn(s)",
        "evicted": evicted,
        "kept": max(0, keep),
    }
```

## Verify

```bash
curl -s -X POST "http://127.0.0.1:8080/v1/cache/retain?keep=1" -w "\nHTTP %{http_code}\n"
# → {"status":"ok","message":"Prefix cache trimmed to 1 turn(s)","evicted":N,"kept":1}
```

Then click ⏸️ in the bar — the info light shows "released prefix cache
(kept latest turn)".

## Without the patch

No action needed: `rapidmlx-ctl` detects the 501/404 and falls back to
`POST /v1/cache/clear`. Same button, full clear, still frees the VRAM.
