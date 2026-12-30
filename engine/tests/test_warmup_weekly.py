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
weekly={k:UsageHistory(account_id=k,window='secondary',window_minutes=10080,recorded_at=utc(base),
        reset_at=base+400000,used_percent=v) for k,v in zip('abc',[14,41,47])}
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
        clock.time.return_value=base
        sender.reset_mock()
        accounts_repo=AsyncMock()
        accounts_repo.list_accounts.return_value=accounts
        usage=AsyncMock()
        async def latest(*,window,account_ids):
            return {k:entry(k,base) for k in account_ids} if window=='primary' else weekly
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
        for expected in ('','','a'):
            assert await scheduler._refresh_as_leader()==20
            assert sent()==expected,(expected,sent())
        print('PASS three separate scheduler ticks select lowest weekly usage')
        mix=manual._WarmupMixin()
        mix._repo_factory=MagicMock()
        repos=mix._repo_factory.return_value.__aenter__.return_value
        repos.accounts=accounts_repo
        repos.usage.latest_by_account=AsyncMock(side_effect=lambda window: weekly if window=='secondary' else {k:entry(k,base) for k in 'abc'})
        mock(manual,'get_settings_cache',lambda:NS(get=AsyncMock(return_value=settings)))
        mix._submit_warmup_request=AsyncMock(return_value=manual._WarmupSubmitResult(True,'fake','fake'))
        clock.time.return_value=base+18000
        assert [a.account_id for a in (await mix.warmup(mode='normal',headers={})).submitted]==['a']
        weekly['b'].used_percent=1
        clock.time.return_value+=18000
        assert [a.account_id for a in (await mix.warmup(mode='force',headers={})).submitted]==['b']
        accounts[0].routing_policy,accounts[2].routing_policy='preserve','burn_first'
        print('PASS manual and forced weekly warmup')
        states=[AccountState(a.id,active,primary_window_minutes=300,routing_policy=a.routing_policy) for a in accounts]
        now=datetime(2026,12,28,12,tzinfo=timezone.utc)
        mock(plan,'score_candidate_start',lambda **kw: 100+len(kw['existing_reset_epochs']))
        for state,v in zip(states,[14,41,47]):
            state.secondary_reset_at=int(now.timestamp())+400000
            state.secondary_used_percent=v
        actions=plan.plan_shadow_actions(settings=plan.PlannerSettings(max_warmups_per_day=2),states=states,now=now)
        assert [a.account_id for a in actions]==['a','c'],actions
        from app.core.balancer.logic import warmup_ranks
        policies={a.id:a.routing_policy for a in accounts}
        for values, expected in [([37,41,47],'cba'),([36.99,41,47],'acb'),([47,14,41],'bca'),([47,30,14],'cba')]:
            ranks=warmup_ranks(policies,dict(zip('abc',values)))
            assert ''.join(sorted(ranks,key=ranks.get))==expected
        print('PASS planner cutoff, 10 point threshold and weekly warmup order')
asyncio.run(test())
