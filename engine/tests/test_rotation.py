import asyncio, sqlite3, tempfile
from pathlib import Path
from unittest.mock import patch
from app.modules.limit_warmup import local_spacing as g

async def run():
    base=1800000000
    with tempfile.TemporaryDirectory() as d, patch.object(g,"ROOT",Path(d)), patch.object(g,"time") as clock:
        with sqlite3.connect(Path(d)/"store.db") as db:
            db.executescript("""create table accounts(id,limit_warmup_enabled,status);
              insert into accounts values('a',1,'active'),('b',1,'rate_limited'),('c',1,'active'),('d',0,'active');
              create table usage_history(id integer primary key,account_id,window,window_minutes,used_percent,reset_at,recorded_at);
              create table request_logs(account_id,requested_at,request_kind);""")
        with g._open() as slots:
            slots.executemany("insert into sent values(?,?)",[('a',base-18000),('b',base-17962),('c',base-10500)])
        clock.time.return_value=base
        assert await g.admit('a') is None
        clock.time.return_value=base+38
        assert await g.admit('b')==base+6000
        assert await g.admit('c') is None
        assert await g.admit('d') is None
        assert not await g.reserve('b')
        assert await g.delays()=={'b':base+6000}
        clock.time.return_value=base+6000
        assert await g.reserve('b')
        assert await g.admit('b') is None
        clock.time.return_value=base+7500
        assert await g.admit('c')==base+12000
        for i in range(2,32):
            clock.time.return_value=base+i*6000
            key='abc'[i%3]
            assert await g.admit(key) is None
            assert not await g.reserve(key)
        clock.time.return_value+=18000
        result=await asyncio.gather(g.admit('a'),g.admit('b'),g.admit('c'))
        assert result.count(None)==1,result
        with sqlite3.connect(Path(d)/"store.db") as db:
            db.execute("update accounts set limit_warmup_enabled=0 where id='b'")
        clock.time.return_value+=6000
        key=next(k for k,r in zip('abc',result) if r and k!='b')
        assert await g.admit(key)==clock.time.return_value+3000
        print("PASS collision, real traffic, shared slots, disabled, 30 rotations, concurrent claims, resizing")
asyncio.run(run())
