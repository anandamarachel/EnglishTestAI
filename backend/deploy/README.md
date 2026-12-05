# Deploying to one server (Azure for Students)

This runs the whole backend on a single Linux VM: PostgreSQL, the API, the AI worker and
**Caddy**, which serves HTTPS with a free Let's Encrypt certificate. Only ports 80 and 443
are public; the database and API stay on Docker's private network.

| File | Purpose |
|---|---|
| `compose.prod.yaml` | Production overlay on top of `compose.yaml` (adds Caddy, hides other ports) |
| `Caddyfile` | HTTPS; `/api/*` to the API, `/admin/*` to the web admin, `/` redirects to `/admin/` |
| `build-admin-web.sh` | Builds the web admin for the server (run on a computer with Flutter) |
| `env.production.example` | Template for the server's `.env` |
| `init-env.sh` | Creates `.env` with random secrets (`make prod-env`) |
| `backup.sh` | Backs up the database and audio into `backups/` (`make prod-backup`) |

## 1. Create the VM (Azure portal)

- **Image:** Ubuntu Server 24.04 LTS (x64).
- **Region:** student subscriptions only allow a few regions; other regions fail validation
  with `RequestDisallowedByAzure`. List yours in Cloud Shell:
  `az policy assignment list --disable-scope-strict-match --query "[?parameters.listOfAllowedLocations].parameters.listOfAllowedLocations.value" -o tsv`
  (we use **Korea Central**). Create a new resource group in the same region.
- **Size:** a 2 vCPU / 4 GB size around USD 30–35/month, e.g. **B2als_v2** or **B2ls_v2**
  (the default D-series costs about USD 90 and may be unavailable).
- **Authentication:** SSH public key. Keep the downloaded `.pem` file private.
- **Inbound ports:** 80 (HTTP) and 443 (HTTPS) open to everyone; 22 (SSH) only from your IP
  if possible. Port 80 is needed for the HTTPS certificate.
- **Disk:** Standard SSD, 64 GB.
- After creation: open the VM's **Public IP address → Configuration** and set a
  **DNS name label** (e.g. `englishday`). Your domain becomes
  `englishday.<region>.cloudapp.azure.com`.
- Optional but recommended: **Cost Management → Budgets**, alert at USD 50.

## 2. Prepare the server (once)

On your computer:

```sh
mkdir -p ~/.ssh && mv ~/Downloads/YOUR_KEY.pem ~/.ssh/englishday.pem && chmod 600 ~/.ssh/englishday.pem
ssh -i ~/.ssh/englishday.pem azureuser@YOUR_DOMAIN
```

On the server:

```sh
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker azureuser
sudo apt-get install -y make
exit
```

Log in again (so the `docker` group applies) and check `docker compose version` works.

## 3. Copy the backend to the server

On your computer, from the repository root. This never copies your local `.env`, data or
test recordings:

```sh
rsync -av -e "ssh -i ~/.ssh/englishday.pem" \
  --exclude .env --exclude .venv --exclude var --exclude backups \
  --exclude stress_results --exclude jawaban.wav --exclude __pycache__ --exclude admin-web \
  backend/ azureuser@YOUR_DOMAIN:~/english-day/backend/
```

## 4. Configure and start

On the server:

```sh
cd ~/english-day/backend
make prod-env DOMAIN=YOUR_DOMAIN
nano .env            # paste the ROUTER_API_KEY value, save with Ctrl+O, exit with Ctrl+X
make prod-start
```

The first start builds the image (a few minutes) and gets the certificate. Check it:

```sh
curl https://YOUR_DOMAIN/api/v1/health/ready
make prod-logs       # the worker should say "Using AI engine: 9router ..."
```

Swagger (`/docs`) is turned off in production on purpose.

## 4b. Classes and the first admin

Students must choose a class when they register, so add the school's classes first:

```sh
make prod-classes ARGS="add X-A --grade 10 --homeroom 'Ibu Sari'"
make prod-classes                       # list classes and student counts
make prod-classes ARGS="update X-A --name X-1"
make prod-classes ARGS="delete X-1"     # only when no student is in it
```

Create a web admin account (it asks for the password twice):

```sh
make prod-create-admin EMAIL=admin@sman10gowa.sch.id NAME="Admin Sekolah"
```

Forgot the admin password? Set a new one (logs out the old sessions):

```sh
docker compose -f compose.yaml -f deploy/compose.prod.yaml --profile full run --rm --no-deps \
  migrate python -m app.modules.admin.create_admin --email admin@sman10gowa.sch.id --reset-password
```

## 4c. Web admin

The web admin is served by Caddy at `https://YOUR_DOMAIN/admin/` (same domain as the API,
so no CORS setting is needed). Build it on your computer, then upload it:

```sh
backend/deploy/build-admin-web.sh YOUR_DOMAIN
rsync -av --delete -e "ssh -i ~/.ssh/englishday.pem" admin/build/web/ \
  azureuser@YOUR_DOMAIN:~/english-day/backend/admin-web/
```

Upload **before** the first `make prod-start` that includes the web admin: otherwise
Docker creates an empty `admin-web` folder owned by root and the upload is refused (fix:
`sudo chown -R azureuser: ~/english-day/backend/admin-web`). After that first start, new
uploads are live at once (a browser reload picks them up).

## 5. Daily backups

```sh
crontab -e
```

Add this line (backs up every night at 02:00 server time, keeps 14 days):

```
0 2 * * * cd /home/azureuser/english-day/backend && deploy/backup.sh >> backups/backup.log 2>&1
```

Backups stay on the same VM, so download them now and then (step 8).

## 6. Build the Android app

On your computer, in `frontend/`, set `API_BASE_URL=https://YOUR_DOMAIN/api/v1` in `.env`,
then:

```sh
fvm spawn 3.41.9 build apk --release --dart-define-from-file=.env
```

The APK is in `build/app/outputs/flutter-apk/app-release.apk`; share it with the students.

## 7. Updating the code

Repeat the `rsync` from step 3, then on the server run `make prod-start` again. It rebuilds,
applies new migrations and keeps all data. For web admin changes, repeat step 4c.

## 8. When the month is over

1. On the server: `make prod-backup`.
2. On your computer, download the backups:
   `scp -i ~/.ssh/englishday.pem -r azureuser@YOUR_DOMAIN:~/english-day/backend/backups .`
3. In the Azure portal, **delete the whole resource group** of the VM. Stopping the VM is not
   enough: the disk and public IP keep using credit.

The backups contain student accounts, writing and voice recordings: store them privately
and delete them when the school no longer needs them.

## Known limits

- **Forgot password returns 503 in production.** There is no email provider yet, so reset
  emails cannot be sent. Students who forget a password need a new account until one is added.
- **AI depends on 9router.** If it is down or the key is wrong, AI jobs fail (they can be
  retried later); login, history and finished results keep working.
- Per-IP limits allow a whole class behind one school IP to register at once
  (`REGISTER_ATTEMPTS_PER_WINDOW` and `REFRESH_ATTEMPTS_PER_WINDOW` in `.env`).
