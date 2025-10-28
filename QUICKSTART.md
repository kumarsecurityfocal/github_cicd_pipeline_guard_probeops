# ProbeOps Quality Gate - Quick Start Guide

Get automated deployment quality gates with rollback in **5 minutes**.

## 📋 Prerequisites

Before you start, make sure you have:

1. **ProbeOps API Key** - Get yours at [probeops.com](https://probeops.com)
2. **GitHub Repository** - Your application code
3. **Deployment Target** - A publicly accessible URL for your app
4. **SSH Access** - (Only for rollback template) To your server

---

## 🎯 Which Template Should I Use?

| Template | Best For | Features |
|----------|----------|----------|
| **deploy-simple.yml** | Getting started, testing | ✅ Baseline capture<br>✅ Validation<br>❌ No rollback |
| **deploy-with-rollback.yml** | Production deployments | ✅ Baseline capture<br>✅ Container backup<br>✅ Validation<br>✅ **Automatic rollback** |

**Recommendation:** Start with `deploy-simple.yml` to learn, then switch to `deploy-with-rollback.yml` for production.

---

## 🚀 Setup Steps

### Step 1: Copy the Template

Choose your template and copy it to your repository:

```bash
# Create workflows directory
mkdir -p .github/workflows

# Copy the template (choose one):
cp docs/templates/deploy-simple.yml .github/workflows/deploy.yml
# OR
cp docs/templates/deploy-with-rollback.yml .github/workflows/deploy.yml
```

### Step 2: Copy the Script

```bash
# Create scripts directory
mkdir -p .github/scripts

# Copy the ProbeOps guard script
cp docs/templates/probeops-pipeline-guard.sh .github/scripts/

# Make it executable
chmod +x .github/scripts/probeops-pipeline-guard.sh
```

### Step 3: Configure GitHub Secrets

Go to your GitHub repository: **Settings** → **Secrets and variables** → **Actions** → **New repository secret**

#### Required for ALL Templates:

| Secret Name | Value | Where to Get It |
|-------------|-------|-----------------|
| `PROBEOPS_API_KEY` | Your ProbeOps API key | [probeops.com](https://probeops.com) dashboard |

#### Additional for Rollback Template:

| Secret Name | Value | Example |
|-------------|-------|---------|
| `SSH_USER` | SSH username | `ubuntu` or `ec2-user` |
| `SSH_HOST` | Server hostname/IP | `myapp.com` or `192.168.1.10` |
| `SSH_PRIVATE_KEY` | Full SSH private key | `-----BEGIN OPENSSH PRIVATE KEY-----...` |
| `PRODUCTION_ENV` | Your `.env` file contents | `DATABASE_URL=postgres://...` |

### Step 4: Customize the Template

Open `.github/workflows/deploy.yml` and update:

#### 🔹 Your Application URL (Line 37)

```yaml
env:
  TARGET_URL: https://authlint.com  # ← CHANGE to your app URL
```

#### 🔹 Performance Threshold (Line 40-42)

```yaml
env:
  PERF_THRESHOLD: "2.0"  # Triggers rollback if 2x slower than baseline
```

**Adjust based on your needs:**
- `"1.5"` = Stricter (triggers at 1.5x slower)
- `"2.0"` = Recommended for most apps
- `"3.0"` = More lenient (triggers at 3x slower)

#### 🔹 Optional: Customize Health Checks

Add these environment variables to customize what gets checked:

```yaml
env:
  # Which endpoint to check for performance
  HEALTH_ENDPOINT: /api/health

  # Optional: Verify specific text appears on your page
  CONTENT_KEYWORD: "Welcome"

  # Optional: Test a specific API endpoint
  API_TEST_ENDPOINT: /api/users
  API_EXPECTED_STATUS: 200
```

**Note:** If you leave `CONTENT_KEYWORD` or `API_TEST_ENDPOINT` empty, those checks are skipped.

#### 🔹 For Rollback Template: Update Container Names

If your Docker containers have different names, search and replace:

```yaml
# Find all instances of:
authlint-backend
authlint-frontend
authlint-auth-node

# Replace with your container names:
myapp-backend
myapp-frontend
myapp-worker
```

### Step 5: Commit and Deploy

```bash
git add .github/
git commit -m "Add ProbeOps quality gate"
git push origin main
```

Go to **Actions** tab in GitHub and watch your workflow run!

---

## 📊 What Happens During Deployment

### Normal Deployment Flow

```
1. ✅ Baseline Captured (e.g., 45ms response time)
2. 💾 Container Backup (rollback template only)
3. 🚀 Deploy New Version
4. ⏳ Wait 30s for Stabilization
5. 🔍 Validation Checks:
   - Performance: 48ms ✅ (within 2x threshold)
   - Content: "JWT" found ✅
   - API: Returns 200 ✅
6. ✅ ALL CHECKS PASSED
7. 🧹 Cleanup old backups
8. 🎉 DEPLOYMENT SUCCESSFUL
```

### Failed Deployment Flow (Rollback Template)

```
1. ✅ Baseline Captured (45ms)
2. 💾 Container Backup
3. 🚀 Deploy New Version
4. ⏳ Wait 30s
5. 🔍 Validation Checks:
   - Performance: 150ms ❌ (exceeds 2x threshold)
   - Content: "JWT" found ✅
   - API: Returns 200 ✅
6. ❌ 1 CHECK FAILED
7. 🔄 ROLLBACK TRIGGERED:
   - Stop failed containers
   - Restore previous images
   - Restart with old version
   - Verify health
8. ✅ System Restored
9. ❌ DEPLOYMENT FAILED (but app still works!)
```

---

## 🧪 Testing the Setup

### Test Demo Rollback (Rollback Template Only)

Want to see the rollback in action?

1. Go to **Actions** → Your workflow
2. Click **"Run workflow"**
3. ✅ Check **"Enable rollback demonstration"**
4. Click **"Run workflow"**

This will:
- Add a 100ms delay to your app
- Trigger the rollback automatically
- Restore your system
- Show you how it works!

### Test Locally

Before committing, test the script locally:

```bash
export PROBEOPS_API_KEY="your-api-key"
export TARGET_URL="https://your-app.com"
.github/scripts/probeops-pipeline-guard.sh baseline
```

Expected output:
```
ℹ ProbeOps Pipeline Guard - BASELINE
✅ HTTP Status: 200
✅ Total Time: 0.045s (45ms execution)
✅ Baseline captured successfully!
```

---

## 🔧 Configuration Examples

### Example 1: E-Commerce Site

```yaml
env:
  TARGET_URL: https://myshop.com
  HEALTH_ENDPOINT: /health
  CONTENT_KEYWORD: "Shop Now"
  API_TEST_ENDPOINT: /api/products
  PERF_THRESHOLD: "2.0"
```

### Example 2: SaaS Dashboard

```yaml
env:
  TARGET_URL: https://dashboard.myapp.com
  HEALTH_ENDPOINT: /api/status
  CONTENT_KEYWORD: "Dashboard"
  API_TEST_ENDPOINT: /api/v1/user/profile
  API_EXPECTED_STATUS: 401  # Expecting auth required
  PERF_THRESHOLD: "1.5"  # Stricter threshold
```

### Example 3: Minimal Setup (Performance Only)

```yaml
env:
  TARGET_URL: https://myapp.com
  HEALTH_ENDPOINT: /
  # Leave CONTENT_KEYWORD and API_TEST_ENDPOINT empty to skip those checks
  PERF_THRESHOLD: "3.0"
```

---

## 🐛 Troubleshooting

### Issue: "PROBEOPS_API_KEY not set"

**Solution:**
- Go to Settings → Secrets → Actions
- Verify the secret name is exactly `PROBEOPS_API_KEY` (case-sensitive)
- Re-add the secret if needed

### Issue: "SSH connection failed"

**Solution:**
```bash
# Test SSH locally first
ssh -i ~/.ssh/your-key user@your-server

# Verify your SSH_PRIVATE_KEY secret includes the full key:
-----BEGIN OPENSSH PRIVATE KEY-----
...complete key content...
-----END OPENSSH PRIVATE KEY-----
```

### Issue: "Performance threshold always fails"

**Solution:**
- Check if your app is actually slow
- Increase threshold: `PERF_THRESHOLD: "3.0"`
- Check baseline: Is 2x the baseline realistic?
- Add absolute threshold: `PERF_THRESHOLD_MS: "1000"` (1 second)

### Issue: "Rollback not working"

**Solution:**
- Verify container names match your `docker-compose.yml`
- Check Docker images exist: `ssh user@server "docker images"`
- Ensure `:rollback` tags are created during backup step
- Review workflow logs for specific error messages

### Issue: "Content verification failed"

**Solution:**
```bash
# Check what content is actually returned
curl https://your-app.com

# Update CONTENT_KEYWORD to match actual text
# or leave it empty to skip this check
```

### Issue: "Rate limit exceeded"

**Cause:** Free tier allows 25 API calls/hour (about 4 deployments)

**Solution:**
- Wait 1 hour for reset
- Upgrade your ProbeOps plan
- Deploy less frequently during testing

---

## 💡 Best Practices

### 1. Start Simple
- Use `deploy-simple.yml` first to learn
- Test thoroughly before adding rollback
- Gradually tighten thresholds

### 2. Set Realistic Thresholds
```yaml
# Good: Catches real issues
PERF_THRESHOLD: "2.0"

# Too strict: False alarms
PERF_THRESHOLD: "1.1"

# Too lenient: Misses issues
PERF_THRESHOLD: "10.0"
```

### 3. Test Rollback Monthly
- Run demo mode monthly
- Verify rollback works
- Ensure team knows the process

### 4. Monitor Your Baselines
Keep an eye on baseline drift:
```yaml
# Baselines getting slower? Might indicate technical debt
Baseline: 45ms → 60ms → 80ms → 120ms ⚠️
```

---

## 📚 Next Steps

Once you have the basic setup working:

1. ✅ Fine-tune your performance thresholds
2. ✅ Add custom health checks for your specific needs
3. ✅ Set up Slack/email notifications (optional)
4. ✅ Test rollback in staging environment
5. ✅ Deploy to production with confidence!

---

## 💬 Need Help?

- **ProbeOps Docs:** https://docs.probeops.com
- **Email Support:** support@probeops.com
- **GitHub Issues:** [Report a problem](https://github.com/kumarprobeops/authlint/issues)

---

**You're ready!** 🚀 Push your changes and watch ProbeOps guard your deployments.
