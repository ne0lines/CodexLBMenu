from app.modules.proxy.load_balancer import Account,AccountStatus,RuntimeState,UsageHistory,_state_from_account
from app.core.balancer.logic import select_account
import datetime,time,itertools
def state(name,policy,p,w):
 def row(window,used,minutes):
  return UsageHistory(account_id=name,window=window,used_percent=used,window_minutes=minutes,recorded_at=datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None),reset_at=int(time.time())+minutes*60)
 return _state_from_account(account=Account(id=name,alias=name,plan_type="plus",status=AccountStatus.ACTIVE,routing_policy=policy),primary_entry=row("primary",p,300),secondary_entry=row("secondary",w,10080),runtime=RuntimeState())
for values in itertools.product([0,100],repeat=6):
 states=[state(n,r,*values[i*2:i*2+2]) for i,(n,r) in enumerate(zip(['Orbit','Studio','Atlas'],['burn_first','normal','preserve']))]
 expected=next((s.account_id for i,s in enumerate(states) if max(values[i*2:i*2+2])<100),None)
 chosen=select_account(states).account
 assert (chosen.account_id if chosen else None)==expected,(values,expected,chosen)
print('64 quota combinations passed')
from unittest.mock import patch
for p,w in [(100,0),(0,100)]:
 original=time.time()
 with patch("time.time",return_value=original+700000):
  s=_state_from_account(account=Account(id="A",plan_type="plus",status=AccountStatus.ACTIVE),primary_entry=UsageHistory(recorded_at=datetime.datetime.now(),used_percent=p,window_minutes=300,reset_at=int(original+100)),secondary_entry=UsageHistory(recorded_at=datetime.datetime.now(),used_percent=w,window_minutes=10080,reset_at=int(original+200)),runtime=RuntimeState())
  assert select_account([s]).account is s
print('Expired windows passed')
