"""이어가기 문(CMR_SEND) — on 이 아닌 값(allowlist·오타)이 이어가기를 열지 않는지.

server.py 는 import 할 때 설정을 읽으므로 값마다 새 파이썬 프로세스에서 불러 본다. 임시 데이터 폴더를 쓰고,
vendor 경로를 없는 곳으로 돌려 진짜 cmux 는 건드리지 않는다.
"""
import json
import os
import subprocess
import sys
import tempfile
import textwrap

import pytest

pytest.importorskip("fastapi")
pytest.importorskip("httpx")

AGENT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SID = "aaaaaaaa-1111-2222-3333-444444444444"

RUNNER = textwrap.dedent(r'''
    import json, os, sys
    sys.path.insert(0, os.environ["T_AGENT"])
    import server
    from fastapi.testclient import TestClient
    c = TestClient(server.app)
    r = c.post("/api/v1/history/sessions/" + os.environ["T_SID"] + "/resume", json={})
    print("RESULT " + json.dumps({"mode": server.SEND_MODE, "resume": r.status_code}))
''')


def run(send):
    data = tempfile.mkdtemp(prefix="cch-gate-test-")
    e = {k: v for k, v in os.environ.items() if not k.startswith(("CMR_", "CMUX_"))}
    e.update({"T_AGENT": AGENT, "T_SID": SID, "CMR_DATA": data, "CMR_CLAUDE_DIR": data, "CMR_MACHINE": "test",
              "CMR_CMUX_DASH_DIR": os.path.join(data, "no-vendor"), "CMR_SEND": send})
    p = subprocess.run([sys.executable, "-c", RUNNER], env=e, capture_output=True, text=True, timeout=60)
    line = next((x for x in p.stdout.splitlines() if x.startswith("RESULT ")), None)
    assert line, p.stdout + p.stderr
    return json.loads(line[7:])


@pytest.mark.parametrize("send", ["off", "allowlist", "On-typo", "yes"])
def test_not_on_is_closed(send):
    r = run(send)
    assert (r["mode"], r["resume"]) == ("off", 403)


def test_on_passes_gate():
    r = run("ON")
    assert r["mode"] == "on"
    assert r["resume"] != 403          # 문은 열렸다(이 테스트 환경엔 cmux 가 없어 501 로 멈춘다)
