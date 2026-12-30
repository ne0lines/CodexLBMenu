import asyncio
import hashlib
import sqlite3
import tempfile
from datetime import datetime, timezone
from pathlib import Path
from types import SimpleNamespace as NS
from unittest.mock import patch, AsyncMock, MagicMock

from app.modules import local_reserve as guard
from app.modules.proxy import load_balancer as lb
from app.modules.proxy._load_balancer.unbound_selection import UnboundSelectionOutcome as Result
from app.modules.proxy._service.streaming import helpers
from app.modules.limit_warmup import local_spacing as slots
from app.modules.proxy._service import warmup as manual
from app.modules.quota_planner import warmup as planner

async def run():
    assert Path(guard.__file__).is_relative_to(__import__('sys').prefix)
    now=1800000000
    primary_id,other="d","x"
    with tempfile.TemporaryDirectory() as d, patch.object(guard,"STORE",Path(d)/"store.db"), \
         patch.object(guard,'policy',guard.Policy(digest=hashlib.sha256(primary_id.encode()).hexdigest())), \
         patch.object(guard,'time',NS(time=lambda:now)),patch.object(slots,'ROOT',Path(d)):
        assert await guard.blocked_until(primary_id) and await guard.blocked_until(other) is None
        db=sqlite3.connect(guard.STORE)
        db.executescript("""create table usage_history(id integer primary key,account_id,window,window_minutes,
            used_percent,reset_at,recorded_at);""")
        def sample(used,age=0,reset=now+1000,minutes=300,window='primary',replace=True):
            if replace:
                db.execute("delete from usage_history")
            db.execute("insert into usage_history values(NULL,?,?,?,?,?,?)",
                (primary_id,window,minutes,used,reset,datetime.fromtimestamp(now-age,timezone.utc).replace(tzinfo=None).isoformat(' ')))
            db.commit()
        check=guard.blocked_until
        assert await check(primary_id)
        with patch.object(guard, "policy", guard.Policy(digest=guard.policy.digest, reserve=15, buffer=8)):
            sample(76.99)
            assert await check(primary_id) is None
            sample(77)
            assert await check(primary_id) == now + 1000
            assert await check(other) is None
        print("PASS custom reserve and margin stop at 23 percent remaining")
        for pct in [0,20,70,83.99]:
            sample(pct)
            sample(100,window="secondary",minutes=10080,replace=False)
            assert await check(primary_id) is None
        for pct in [84,89,90,90.01,100,None,-1,110]:
            sample(pct)
            assert await check(primary_id) and await check(other) is None
        for kw in [dict(age=91),dict(age=-6),dict(reset=now),dict(reset=None),dict(minutes=10080),dict(reset=now+20000)]:
            sample(1,**kw)
            assert await check(primary_id)
        sample(92,age=60)
        sample(29,reset=now+1001,replace=False)
        assert await check(primary_id)
        sample(0,reset=now+18000,replace=False)
        assert await check(primary_id) is None
        print("PASS five-hour only, missing/stale/expired data, boundary, lower late sample, reset")
        sample(90)
        primary_id_account=lb.Account(id=primary_id,alias="renamed",status=lb.AccountStatus.ACTIVE,routing_policy="burn_first")
        fallback=lb.Account(id=other,status=lb.AccountStatus.ACTIVE)
        inputs=lb._SelectionInputs(accounts=[primary_id_account,fallback],latest_primary={},latest_secondary={},latest_monthly={})
        bal=lb.LoadBalancer(None)
        bal._load_selection_inputs=AsyncMock(return_value=inputs)
        async def route(owner,request):
            pool=request.selection_inputs
            assert pool.accounts==[fallback] and pool.effective_continuity_owner_candidates==inputs.accounts
            assert pool.effective_sticky_mutation_authority_account_ids=={primary_id,other}
            return Result(pool,fallback,None,None,None)
        with patch.object(lb,'run_unbound_selection_path',side_effect=route) as routed, \
             patch.object(lb,'get_settings_cache',return_value=NS(get=AsyncMock(return_value=NS(limit_warmup_enabled=False)))):
            for strategy in ('reset_drain','capacity_weighted','sequential_drain'):
                assert (await bal.select_account(routing_strategy=strategy,prefer_earlier_reset_window='primary')).account==fallback
            owner=await bal.select_account(required_account_id=primary_id,required_account_is_ownership_constraint=True)
            assert not owner.account and owner.resets_at==now+1000
            bal._load_selection_inputs.return_value=lb.replace(inputs,accounts=[primary_id_account])
            assert (await bal.select_account(routing_strategy='single_account')).account is None
            assert (await bal.check_opportunistic_admission(model=None,account_ids={primary_id},prefer_earlier_reset_accounts=True,
                routing_strategy="reset_drain",budget_threshold_pct=95)).account is None
            bal._load_selection_inputs.return_value=inputs
            for kind in ['stream','response_create']:
                assert await bal.acquire_account_lease(primary_id,kind=kind) is None
            assert await bal.account_pressure_snapshot(primary_id)==(0,0,0.0)
            sample(50)
            async def race(owner,request):
                assert primary_id_account in request.selection_inputs.accounts
                sample(90)
                return Result(inputs,primary_id_account,"lease",None,None)
            routed.side_effect=race
            bal.release_account_lease=AsyncMock()
            assert not (await bal.select_account()).account
            bal.release_account_lease.assert_awaited_once_with('lease')
        print('PASS fallback, hard owner, single account, bridge, opportunistic, concurrent refresh and lease cleanup')
        assert not any(await asyncio.gather(*(slots.reserve(primary_id) for _ in range(8))))
        assert not (Path(d)/"warmup-spacing.sqlite").exists()
        try:
            await helpers._resolve_upstream_route_for_account(None,primary_id_account,operation="responses")
            assert False
        except helpers.ProxyResponseError as exc:
            assert exc.status_code==429
        mix=manual._WarmupMixin()
        mix._repo_factory=MagicMock()
        repos=mix._repo_factory.return_value.__aenter__.return_value
        repos.accounts.list_accounts=AsyncMock(return_value=[primary_id_account])
        repos.usage.latest_by_account=AsyncMock(return_value={})
        mix._submit_warmup_request=AsyncMock()
        with patch.object(manual,'get_settings_cache',lambda:NS(get=AsyncMock(return_value=NS(warmup_model='fake',prohibit_fast_mode=False)))):
            result=await mix.warmup(mode='force',headers={})
            assert not result.submitted and result.skipped[0].reason==guard.CODE
            mix._submit_warmup_request.assert_not_awaited()
        service=object.__new__(planner.QuotaWarmupService)
        service._planner=AsyncMock()
        service._planner.get_settings.return_value=NS(mode="auto",warmup_model_preference='fake')
        service._accounts=AsyncMock()
        service._accounts.get_by_id.return_value=primary_id_account
        service._execution_gate=AsyncMock(return_value=(True,'ok'))
        service._result_from_update_or_current=AsyncMock()
        service._send_warmup_probe=AsyncMock()
        await service.warm_now(account_id=primary_id,force_probe=True)
        service._send_warmup_probe.assert_not_awaited()
        assert service._planner.update_decision_status.await_args.kwargs['reason']==guard.CODE
        print('PASS concurrent reservations, route check, forced manual warmup and planner bypass attempts')
        from app.modules.automations import service as auto
        from app.modules.limit_warmup import service as warm
        sender=object.__new__(warm.StreamingLimitWarmupSender)
        primary_id_account.limit_warmup_enabled=True
        sender._auth_lock=asyncio.Lock()
        sender._ensure_fresh=AsyncMock(return_value=primary_id_account)
        sender._resolve_upstream_route=AsyncMock(return_value=None)
        sender._encryptor=MagicMock()
        with patch.object(warm,'stream_responses') as send:
            result=await sender.send(primary_id_account,model='fake',prompt='test')
            assert result.error_code==guard.CODE
            send.assert_not_called()
        ping=object.__new__(auto.AutomationsService)
        ping._accounts_repository=AsyncMock()
        ping._accounts_repository.get_by_id.return_value=primary_id_account
        ping._auth_manager=AsyncMock()
        ping._auth_manager.ensure_fresh.return_value=primary_id_account
        ping._repository=AsyncMock()
        ping._encryptor=MagicMock()
        ping._to_run_data=MagicMock()
        ping._is_account_eligible_for_automation=MagicMock(return_value=True)
        job=NS(account_ids=[primary_id],include_paused_accounts=True)
        run=NS(id=1,cycle_key=None,model="fake",reasoning_effort=None,prompt='test')
        with patch.object(auto,"_resolve_upstream_route_for_account",AsyncMock(return_value=None)), patch.object(auto,"core_compact_responses") as send:
            await ping._execute_claimed_run(job,run,forced_account_id=primary_id)
            send.assert_not_called()
            assert ping._repository.complete_run.await_args.kwargs["error_code"]==guard.CODE
        print("PASS automatic warmup and forced automation before network dispatch")
        db.close()

asyncio.run(run())
