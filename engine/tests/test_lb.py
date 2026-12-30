import asyncio
from types import SimpleNamespace as NS
from unittest.mock import patch,AsyncMock
from app.modules.proxy import load_balancer as lb
from app.modules.proxy._load_balancer.unbound_selection import UnboundSelectionOutcome as Result

async def run():
    bal=lb.LoadBalancer(None)
    a,b=lb.Account(id='a'),lb.Account(id='b')
    inputs=lb._SelectionInputs(accounts=[a,b],latest_primary={},latest_secondary={},latest_monthly={})
    bal._load_selection_inputs=AsyncMock(return_value=inputs)
    settings=NS(limit_warmup_enabled=True,routing_strategy='reset_drain',prefer_earlier_reset_window='primary')
    async def choose(**kw):
        return await bal.select_account(routing_strategy='reset_drain',prefer_earlier_reset_window='primary',**kw)
    async def select(owner,request):
        assert request.selection_inputs.accounts==[b]
        return Result(request.selection_inputs,b,None,None,None)
    with patch.object(lb,'get_settings_cache',return_value=NS(get=AsyncMock(return_value=settings))), \
         patch.object(lb.local_spacing,'delays',AsyncMock(return_value={'a':2000.5})) as delays, \
         patch.object(lb.local_spacing,'admit',AsyncMock(return_value=None)) as admit, \
         patch.object(lb,'run_unbound_selection_path',side_effect=select) as route:
        assert (await choose()).account==b
        delays.return_value={'a':2000.5,'b':2000.5}
        result=await choose()
        assert result.resets_at==2001 and result.error_code==lb.USAGE_LIMIT_REACHED
        delays.return_value={'a':2000.5}
        admit.return_value=2000.5
        route.side_effect=None
        route.return_value=Result(inputs,a,'lease',None,None)
        bal.release_account_lease=AsyncMock()
        assert (await choose(required_account_id='a',required_account_is_ownership_constraint=True)).resets_at==2001
        bal.release_account_lease.assert_awaited_once_with('lease')
        assert await bal.acquire_account_lease('a',kind='stream') is None
        route.return_value=Result(inputs,None,None,'exhausted',lb.USAGE_LIMIT_REACHED,4000)
        assert (await choose()).resets_at==2001
        settings.limit_warmup_enabled=False
        assert (await choose()).resets_at==4000
        print('PASS pool filtering, retry timestamp, pinned owner, lease cleanup, bridge, exhaustion, opt-out')
asyncio.run(run())
