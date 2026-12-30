import asyncio
import sqlite3
import tempfile
from pathlib import Path
from datetime import datetime
from types import SimpleNamespace as NS
from unittest.mock import AsyncMock, patch
from app.modules.limit_warmup import service as s, local_spacing as g

async def run():
    base=1800000000
    with tempfile.TemporaryDirectory() as d, patch.object(g,"ROOT",Path(d)), patch.object(g,"time") as clock:
        with sqlite3.connect(Path(d)/"store.db") as db:
            db.executescript("""create table accounts(limit_warmup_enabled, status);
            insert into accounts values(1,'active'),(1,'active'),(1,'rate_limited'),(1,'paused'),(0,'active');
            alter table accounts add column id; update accounts set id=char(96+rowid); create table usage_history(id,account_id,window,used_percent,reset_at,recorded_at); create table request_logs(account_id,requested_at,request_kind);""")
            db.execute("insert into request_logs values(?,?,'warmup')",('c',datetime.utcfromtimestamp(base-6000).isoformat()))
        clock.time.return_value=base-0.01
        assert not await g.reserve('a')
        clock.time.return_value=base
        repo=AsyncMock()
        repo.latest_by_account.return_value={}
        repo.try_create_attempt.return_value=NS(id=1)
        sender=AsyncMock()
        sender.send.return_value=s.LimitWarmupSendResult('fake',True,1)
        service=s.LimitWarmupService(repo,AsyncMock(),sender=sender)
        service._resolve_model=lambda *args:'fake'
        settings=NS(limit_warmup_enabled=True,limit_warmup_windows='both',limit_warmup_staggered_idle_enabled=True,
            limit_warmup_idle_threshold_percent=5,limit_warmup_cooldown_seconds=3600,limit_warmup_model='fake',
            limit_warmup_prompt='test',limit_warmup_min_available_percent=100)
        def entry(ts,reset,used):
            return NS(window='primary',window_minutes=300,recorded_at=datetime.utcfromtimestamp(ts),reset_at=reset,used_percent=used)
        async def tick(key,offset,first=False):
            clock.time.return_value=base+offset
            account=NS(id=key,status=s.AccountStatus.ACTIVE,limit_warmup_enabled=True,plan_type='plus')
            after=entry(base+offset,base+18000,0)
            before=entry(base-1,base,99) if first else after
            await service.run_after_usage_refresh(accounts=[account], settings=settings,
                before_primary={key:before},after_primary={key:after},before_secondary={},after_secondary={})
        await tick('a',0,True)
        await tick('b',38,True)
        assert sender.send.await_count==1 and await g.pending('b')
        await tick('b',5999)
        assert sender.send.await_count==1
        await tick('b',6000)
        assert sender.send.await_count==2 and not await g.pending('b')
        for i in range(2,32):
            clock.time.return_value=base+i*6000
            assert not await g.reserve('abc'[(i-1)%3])
            assert sum(await asyncio.gather(*(g.reserve('abc'[i%3]) for _ in range(8))))==1
        clock.time.return_value+=6000
        assert sum(await asyncio.gather(*(g.reserve(str(k)) for k in range(10))))==1
        print("PASS history, 38s reset collision, delayed refresh, 30 slots, concurrent dispatch")
asyncio.run(run())
