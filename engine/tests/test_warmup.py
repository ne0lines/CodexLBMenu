import asyncio, sqlite3, tempfile, time
from pathlib import Path
from unittest.mock import patch, AsyncMock, MagicMock
from datetime import datetime, timezone
from types import SimpleNamespace as NS
from contextlib import ExitStack
from app.modules.limit_warmup import service as s, local_spacing as g
from app.core.usage import refresh_scheduler as sched
from app.modules.proxy._service import warmup as manual
from app.modules.proxy._load_balancer import sticky_selection as sticky
from app.modules.quota_planner import logic as plan
from app.core.balancer.logic import AccountState
from app.db.models import Account,AccountStatus,UsageHistory,StickySessionKind
active=AccountStatus.ACTIVE
accounts=[Account(id=k,status=active,routing_policy=p,limit_warmup_enabled=True,plan_type='plus') for k,p in zip('abc',['preserve','normal','burn_first'])]
settings=NS(limit_warmup_enabled=True,limit_warmup_windows='both',limit_warmup_staggered_idle_enabled=True,
    limit_warmup_idle_threshold_percent=5,limit_warmup_cooldown_seconds=3600,limit_warmup_model='fake',
    limit_warmup_prompt='test',limit_warmup_min_available_percent=100,warmup_model='fake',prohibit_fast_mode=False)
base=int(time.time())
def utc(ts): return datetime.fromtimestamp(ts,timezone.utc).replace(tzinfo=None)
def entry(k,ts,used=0):
    return UsageHistory(account_id=k,window='primary',window_minutes=300,recorded_at=utc(ts),reset_at=ts+18000,used_percent=used)
async def test():
    with tempfile.TemporaryDirectory() as d, ExitStack() as stack:
        mock=lambda obj,k,val:stack.enter_context(patch.object(obj,k,val))
        mock(g,'ROOT',Path(d))
        clock=mock(g,'time',MagicMock())
        clock.time.return_value=base
        mock(s,'utcnow',lambda:utc(clock.time()))
        with sqlite3.connect(Path(d)/'store.db') as db:
            db.executescript("""create table accounts(id,limit_warmup_enabled,status);
              insert into accounts values('a',1,'active'),('b',1,'active'),('c',1,'active');
              create table usage_history(id integer primary key,account_id,window,window_minutes,used_percent,reset_at,recorded_at);
              create table request_logs(account_id,requested_at,request_kind);""")
        repo=AsyncMock()
        repo.latest_by_account.side_effect=lambda *args: {}
        repo.try_create_attempt.return_value=NS(id=1)
        sender=AsyncMock()
        sender.send.return_value=s.LimitWarmupSendResult('fake',True,1)
        service=s.LimitWarmupService(repo,AsyncMock(),sender=sender)
        service._resolve_model=lambda *args:'fake'
        def sent():return ''.join(c.args[0].id for c in sender.send.await_args_list)
        async def tick(offset,reset=False):
            clock.time.return_value=base+offset
            rows={k:entry(k,base+offset) for k in 'abc'}
            before={k:entry(k,base+offset-18000,99) for k in 'abc'} if reset else rows
            await service.run_after_usage_refresh(accounts=accounts,settings=settings,before_primary=before,
                after_primary=rows,before_secondary={},after_secondary={})
        await tick(0,True)
        assert sent()=='c' and await g.pending('a') and await g.pending('b')
        for i in range(1,10):
            await tick(6000*i-1)
            assert len(sent())==i
            await tick(6000*i)
            assert sent()==("cba"*4)[:i+1],sent()
        # Prior order c,a,b,c. An automatic a should not preempt b again.
        with g._open() as slots:
            slots.execute("delete from waiting")
            slots.executemany("insert or replace into sent values(?,?)",[('a',base-12000),('b',base-6000),('c',base)])
        sender.reset_mock()
        await tick(6000,True)
        assert sent()=='',sent()
        await tick(12000)
        assert sent()=='b',sent()
        for i in range(3,14): await tick(i*6000)
        assert sent()=="bac"*4,sent()
        print('PASS simultaneous resets, sliding idle windows, deferred queue, reordered old starts:',sent())
        with g._open() as slots:
            slots.execute("delete from waiting")
            slots.execute("delete from sent")
        clock.time.return_value=base
        sender.reset_mock()
        accounts_repo=AsyncMock()
        accounts_repo.list_accounts.return_value=accounts
        usage=AsyncMock()
        async def latest(*,window,account_ids):
            return {k:entry(k,base) for k in account_ids} if window=='primary' else {}
        usage.latest_by_account.side_effect=latest
        mock(sched,'get_background_session',MagicMock())
        mock(sched,'detach_session_objects',MagicMock())
        mock(sched,'AccountsRepository',lambda session:accounts_repo)
        mock(sched,'UsageRepository',lambda session:usage)
        mock(sched,'SettingsRepository',lambda session:NS(get_or_create=AsyncMock(return_value=settings)))
        mock(sched,'_invalidate_usage_refresh_caches',AsyncMock())
        mock(sched,'build_background_usage_updater',lambda:NS(refresh_accounts=AsyncMock(return_value=True)))
        mock(sched,'StreamingLimitWarmupSender',MagicMock())
        mock(sched,'LimitWarmupService',MagicMock(return_value=service))
        mock(sched.usage_updater_module,'utcnow',lambda:utc(base))
        scheduler=sched.UsageRefreshScheduler(interval_seconds=60,enabled=True)
        for expected in ('','','c'):
            assert await scheduler._refresh_as_leader()==20
            assert sent()==expected,(expected,sent())
        print('PASS three separate scheduler ticks select highest policy even when refreshed last')
        mix=manual._WarmupMixin()
        mix._repo_factory=MagicMock()
        repos=mix._repo_factory.return_value.__aenter__.return_value
        repos.accounts=accounts_repo
        repos.usage.latest_by_account=AsyncMock(return_value={k:entry(k,base) for k in 'abc'})
        mock(manual,'get_settings_cache',lambda:NS(get=AsyncMock(return_value=settings)))
        mix._submit_warmup_request=AsyncMock(return_value=manual._WarmupSubmitResult(True,'fake','fake'))
        clock.time.return_value=base+18000
        assert [a.account_id for a in (await mix.warmup(mode='normal',headers={})).submitted]==['c']
        accounts[0].routing_policy,accounts[2].routing_policy='burn_first','preserve'
        clock.time.return_value+=18000
        assert [a.account_id for a in (await mix.warmup(mode='force',headers={})).submitted]==['a']
        accounts[0].routing_policy,accounts[2].routing_policy='preserve','burn_first'
        print('PASS manual warmup and policy changes')
        states=[AccountState(a.id,active,primary_window_minutes=300,routing_policy=a.routing_policy) for a in accounts]
        now=datetime(2026,12,28,12,tzinfo=timezone.utc)
        mock(plan,'score_candidate_start',lambda **kw: 100+len(kw['existing_reset_epochs']))
        actions=plan.plan_shadow_actions(settings=plan.PlannerSettings(max_warmups_per_day=2),states=states,now=now)
        assert [a.account_id for a in actions]==['c','b'],actions
        for i,state in enumerate(states):
            state.primary_reset_at=int(time.time())+600+i*60
        for pinned,seed in [('c',None),(None,'b')]:
            outcome=await sticky._select_with_stickiness(states=states,account_map={a.id:a for a in accounts},
                sticky_key='soft',sticky_kind=StickySessionKind.PROMPT_CACHE,sticky_repo=AsyncMock(),
                sticky_existing_account_id=pinned,initial_preferred_account_id=seed,reallocate_sticky=False,
                sticky_max_age_seconds=300,prefer_earlier_reset_accounts=True,prefer_earlier_reset_window='primary',
                routing_strategy='reset_drain')
            assert outcome.selection.account.account_id=='a'
        print('PASS quota planner order before daily cutoff, soft pins and seeds')
asyncio.run(test())
