from itertools import permutations, product
from time import time
from app.modules.proxy.load_balancer import AccountStatus, _select_account_preferring_budget_safe
from app.core.balancer.logic import AccountState, select_account, SECONDS_PER_WEEK

now=int(time())
def choose(states,window="primary",strategy="reset_drain"):
    result=_select_account_preferring_budget_safe(states, prefer_earlier_reset=True, prefer_earlier_reset_window=window,
        routing_strategy=strategy,budget_threshold_pct=95)
    return result.account.account_id if result.account else None

for blocked in product([False,True],repeat=3):
    states=[AccountState(n,AccountStatus.RATE_LIMITED if blocked[i] else AccountStatus.ACTIVE,
            reset_at=now+100+i,primary_reset_at=now+100+i,used_percent=99-i*44,
            secondary_reset_at=now+500000+i*86400,routing_policy=p) for i,(n,p) in
            enumerate(zip("abc",["preserve","normal","burn_first"]))]
    active=[s.account_id for s in states if s.status==AccountStatus.ACTIVE]
    for order in permutations(states):
        assert choose(order)==next(iter(active),None),(blocked,choose(order),active)
        for window,strategy in [('secondary','reset_drain'),('primary','sequential_drain')]:
            assert choose(order,window,strategy)==next(reversed(active),None)
for s in states:
    s.status=AccountStatus.ACTIVE
    s.primary_reset_at=now+500
assert choose(states)==choose(states[::-1])=="c"
a,b,c=states
c.cooldown_until=now+20
assert choose(states)=="b"
b.status=AccountStatus.QUOTA_EXCEEDED
assert choose(states)=="a"
b.status=AccountStatus.ACTIVE
c.cooldown_until=None
for s in states:
    s.routing_policy="normal"
assert choose(states)==choose(states[::-1])=="a"
a.primary_reset_at=None
b.primary_reset_at=now-1
a.routing_policy="burn_first"
assert choose(states)=="c"
print("PASS 144 routing permutations, policy ties, missing/expired windows, cooldown, failover")
def pick(at):
    return select_account(states,now=at,routing_strategy='reset_drain',prefer_earlier_reset_window='primary').account
for i,s in enumerate(states):
    s.primary_reset_at=now+100+i*100
    s.secondary_used_percent=25
    s.secondary_reset_at=now+SECONDS_PER_WEEK//2
assert pick(now) is a and pick(now+100) is b and pick(now+200) is c
b.secondary_used_percent=c.secondary_used_percent=85
a.secondary_used_percent=89.9
assert pick(now) is a
a.secondary_used_percent=90
assert pick(now) is b
b.secondary_used_percent=95
assert pick(now) is c
c.secondary_used_percent=92
assert pick(now) is a
b.secondary_used_percent=85
a.secondary_reset_at=now+3600
assert pick(now) is a
a.secondary_reset_at=now-1
assert pick(now) is a
a.secondary_reset_at=None
assert pick(now) is a
print("PASS reset rollover, weekly pacing, fallback, missing and stale weekly data")
a.secondary_reset_at=now+SECONDS_PER_WEEK//2
a.secondary_window_minutes=43200
assert pick(now) is a
a.secondary_window_minutes=10080
a.measured_secondary_used_percent=88
a.secondary_used_percent=98
assert pick(now) is a
a.measured_secondary_used_percent=95
assert pick(now) is b
a.secondary_reset_at=now+SECONDS_PER_WEEK//20
assert pick(now) is a
a.secondary_reset_at+=1
assert pick(now) is b
assert select_account([a],now=now,routing_strategy='reset_drain',prefer_earlier_reset_window='primary').account is a
print("PASS monthly exemption, measured versus in-flight usage, weekly boundary, single owner")
