import json
import os
import pathlib
import sys
import time

from playwright.sync_api import sync_playwright

domain = os.environ["BASE_DOMAIN"]
secrets = pathlib.Path(os.environ["SECRETS"])
out = pathlib.Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)


def secret(name):
    return (secrets / name).read_text().strip()


def shot(page, name, wait=3):
    time.sleep(wait)
    path = out / f"{name}.png"
    page.screenshot(path=str(path), full_page=False)
    print(f"saved {path}")


def safe(fn, name):
    try:
        fn()
    except Exception as exc:
        print(f"failed {name}: {exc}")


with sync_playwright() as p:
    browser = p.chromium.launch(args=["--no-sandbox"])
    viewport = {"width": 1600, "height": 1000}

    def app():
        ctx = browser.new_context(ignore_https_errors=True, viewport=viewport)
        page = ctx.new_page()
        page.goto(f"https://app.{domain}/api/info")
        shot(page, "01-app-info", 1)
        page.goto(f"https://app.{domain}/api/deposits")
        shot(page, "02-app-deposits", 1)
        ctx.close()

    def argocd():
        ctx = browser.new_context(ignore_https_errors=True, viewport=viewport)
        page = ctx.new_page()
        page.goto(f"https://argocd.{domain}/login")
        page.fill("input[name=username]", "admin")
        page.fill("input[name=password]", secret("argocd_admin_password"))
        page.click("button:has-text('Sign In')")
        page.wait_for_url("**/applications**", timeout=30000)
        shot(page, "10-argocd-applications", 6)
        page.goto(f"https://argocd.{domain}/applications/argocd/platform-root?view=tree&resource=")
        shot(page, "11-argocd-app-of-apps", 8)
        page.goto(f"https://argocd.{domain}/applications/argocd/kube-prometheus-stack?view=tree&resource=")
        shot(page, "12-argocd-helm-app", 8)
        ctx.close()

    def grafana():
        ctx = browser.new_context(ignore_https_errors=True, viewport=viewport)
        page = ctx.new_page()
        page.goto(f"https://grafana.{domain}/login")
        page.fill("input[name=user]", "admin")
        page.fill("input[name=password]", secret("grafana_admin_password"))
        page.click("button[type=submit]")
        page.wait_for_load_state("networkidle")
        page.goto(f"https://grafana.{domain}/d/devops-app/deposit-api-performance?orgId=1&from=now-30m&to=now&kiosk")
        shot(page, "20-grafana-app-dashboard", 12)
        page.goto(f"https://grafana.{domain}/d/efa86fd1d0c121a26444b636a3f509a8/kubernetes-compute-resources-cluster?orgId=1&kiosk")
        shot(page, "21-grafana-cluster-resources", 12)
        page.goto(f"https://grafana.{domain}/d/a164a7f0339f99e89cea5cb47e9be617/kubernetes-compute-resources-workload?orgId=1&var-namespace=app&var-workload=devops-app&var-type=deployment&kiosk")
        shot(page, "22-grafana-workload", 12)
        ctx.close()

    def prometheus():
        creds = {"username": "admin", "password": secret("monitoring_password")}
        ctx = browser.new_context(ignore_https_errors=True, viewport=viewport, http_credentials=creds)
        page = ctx.new_page()
        page.goto(f"https://prometheus.{domain}/alerts")
        shot(page, "30-prometheus-alerts", 5)
        page.goto(f"https://prometheus.{domain}/targets?search=devops")
        shot(page, "31-prometheus-targets", 5)
        page.goto(f"https://alertmanager.{domain}/#/alerts")
        shot(page, "32-alertmanager", 5)
        ctx.close()

    def kibana():
        ctx = browser.new_context(ignore_https_errors=True, viewport=viewport)
        page = ctx.new_page()
        page.goto(f"https://kibana.{domain}/login")
        page.fill("input[name=username]", "elastic")
        page.fill("input[name=password]", secret("elastic_password"))
        page.click("button[data-test-subj=loginSubmit]")
        page.wait_for_url("**/app/**", timeout=60000)
        query = "k8s_namespace : \"app\""
        page.goto(
            f"https://kibana.{domain}/app/discover#/?_g=(time:(from:now-1h,to:now))"
            f"&_a=(dataSource:(dataViewId:k8s-logs,type:dataView),query:(language:kuery,query:'{query}'))"
        )
        shot(page, "40-kibana-app-logs", 15)
        page.goto(
            f"https://kibana.{domain}/app/discover#/?_g=(time:(from:now-1h,to:now))"
            "&_a=(dataSource:(dataViewId:k8s-logs,type:dataView),query:(language:kuery,query:'app.log.level : \"ERROR\" or log_level : \"ERROR\"'))"
        )
        shot(page, "41-kibana-error-logs", 15)
        ctx.close()

    def vault():
        ctx = browser.new_context(ignore_https_errors=True, viewport=viewport)
        page = ctx.new_page()
        page.goto(f"https://vault.{domain}/ui/vault/auth?with=token")
        shot(page, "50-vault-login", 4)
        token = json.loads((secrets / "vault-init.json").read_text())["root_token"]
        page.fill("input[name=token]", token)
        page.keyboard.press("Enter")
        page.wait_for_url("**/ui/vault/dashboard**", timeout=30000)
        page.goto(f"https://vault.{domain}/ui/vault/secrets/secret/kv/list")
        shot(page, "51-vault-kv", 5)
        page.goto(f"https://vault.{domain}/ui/vault/access")
        shot(page, "52-vault-auth-methods", 5)
        page.goto(f"https://vault.{domain}/ui/vault/policies/acl")
        shot(page, "53-vault-policies", 5)
        ctx.close()

    targets = {"app": app, "argocd": argocd, "grafana": grafana, "prometheus": prometheus, "kibana": kibana, "vault": vault}
    selected = sys.argv[2:] or list(targets)
    for name in selected:
        safe(targets[name], name)
    browser.close()
