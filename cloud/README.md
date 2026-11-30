# Rerun on a dedicated AWS server

The laptop results share the machine with a desktop, a browser and laptop power
management. This reruns every timed experiment on a bare-metal EC2 instance: the
whole physical server, no hypervisor, no other tenants. Everything is driven from
the laptop with `cloud/remote.sh`; the server only needs SSH.

## Cost and time

- Instance: `c7i.metal-24xl` (Intel Sapphire Rapids, 48 cores / 96 vCPUs). Check
  the current hourly price for your region on the EC2 pricing page.
- The laptop needs about 45 minutes per Python version. With 96 vCPUs there are
  more worker counts to run, so allow 3 to 5 hours for 3.14 and 3.15.
- A forgotten metal instance keeps billing every hour. Terminate it as soon as the
  results are on the laptop (step 7).

## Steps

1. **Billing.** In the Billing console, set a budget alert (for example $30).
   Bare-metal instances need the Paid plan; remaining credits carry over.
2. **Quota.** Service Quotas → Amazon EC2 → "Running On-Demand Standard (A, C, D,
   H, I, M, R, T, Z) instances": request at least 96 vCPUs, in the region you
   will use. Approval can take a day.
3. **Launch.** EC2 → Launch instance:
   - AMI: Ubuntu Server 24.04 LTS (x86_64)
   - Instance type: `c7i.metal-24xl`
   - Key pair: create one, keep the `.pem` file on the laptop (`chmod 400`)
   - Network: allow SSH from "My IP" only
   - Storage: 30 GiB gp3 is enough

   Metal instances take several minutes longer to boot than VMs.
4. **Copy and set up** (on the laptop, in the repo folder):

   ```bash
   export SSH_KEY=~/path/to/key.pem
   cloud/remote.sh <public-ip> push     # copies this repo, not results/
   cloud/remote.sh <public-ip> setup    # uv, tmux, systemd linger, CPU governor
   ```
5. **Start.** The run continues in tmux on the server if SSH drops or the laptop
   sleeps.

   ```bash
   cloud/remote.sh <public-ip> start
   cloud/remote.sh <public-ip> status   # check now and then
   ```

   Quick test first, if you like (a few minutes):
   `VERSIONS=3.14 EXPS=primes REPEATS=1 cloud/remote.sh <ip> start`, then run the
   full `start` after it ends (`cloud/remote.sh <ip> ssh`, then `tmux kill-server`
   and `rm -r freethreaded-vs-multiprocessing/results/aws`).
6. **Fetch.** When `status` shows `All done`:

   ```bash
   cloud/remote.sh <public-ip> fetch    # -> results/aws/
   ```
7. **Terminate** the instance in the EC2 console (Instance state → Terminate),
   and check that its volume was deleted with it.

If the server reboots or the run stops, `start` again: finished experiments are
skipped (`results/aws/py*/done.txt`).

## What comes back

```
results/aws/machine.txt            CPU, kernel, instance type, governor, commit
results/aws/run.log                full console log
results/aws/py3.14/*.csv, *.txt    same files as results/, one folder per version
results/aws/py3.14/summary.txt     analyze.py output
results/aws/py3.14/fig*.png        figures from this run
```

Compare with the laptop: `python3 analyze.py results/aws/py3.14` vs `python3 analyze.py`.

Never commit or share the `.pem` key or AWS access keys.
