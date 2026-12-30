from itertools import permutations, product
from time import time
from app.modules.proxy.load_balancer import AccountStatus, _select_account_preferring_budget_safe
from app.core.balancer.logic import AccountState, select_account, SECONDS_PER_WEEK

now=int(time())
def choose(states,window="primary",strategy="reset_drain"):
    result=_select_account_preferring_budget_safe(states, prefer_earlier_reset=True, prefer_earlier_reset_window=window,
        routing_strategy=strategy,budget_threshold_pct=95)
    return result.account.account_id if result.account else None
for winner in range(3):
    states = [AccountState(str(i), AccountStatus.ACTIVE, primary_reset_at=now+100+i,
              secondary_reset_at=now+500000, secondary_window_minutes=10080,
              secondary_used_percent=47, routing_policy=policy)
              for i,policy in enumerate(['burn_first','normal','preserve'])]
    states[winner].secondary_used_percent=14
    for order in permutations(states):
        assert choose(order)==str(winner)
a,b,c=states
a.secondary_used_percent=24
b.secondary_used_percent=23
assert choose(states)=='0'
a.secondary_used_percent=24.01
assert choose(states)=='2'
c.measured_secondary_used_percent=24
assert choose(states)=='0'
c.measured_secondary_used_percent=None
c.secondary_reset_at=now-1
assert choose(states)=='0'
c.secondary_reset_at=now+500000
c.cooldown_until=now+60
assert choose(states)=='0'
print('PASS weekly priority, permutations, threshold, measured usage, expiry and cooldown')
