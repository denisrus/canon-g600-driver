#!/usr/bin/env python3
"""Exercise the actual macOS backend under a pause longer than the failed test."""
import hashlib
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time

payload=bytes(range(256))*49152  # 12 MiB, beyond socket buffering.
received=bytearray();errors=[]
with socket.socket() as listener:
 listener.setsockopt(socket.SOL_SOCKET,socket.SO_RCVBUF,65536)
 listener.bind(('127.0.0.1',0));listener.listen(1);listener.settimeout(15)
 port=listener.getsockname()[1]
 def receiver():
  try:
   with listener.accept()[0] as connection:
    connection.settimeout(30)
    time.sleep(55)
    while True:
     block=connection.recv(65536)
     if not block:break
     received.extend(block)
  except Exception as e:errors.append(e)
 thread=threading.Thread(target=receiver,daemon=True);thread.start()
 with tempfile.TemporaryDirectory(prefix='g680-slow-test-') as directory:
  source=Path(directory)/'spool.bin';source.write_bytes(payload)
  env=dict(os.environ,DEVICE_URI=f'socket://127.0.0.1:{port}/?contimeout=5&waiteof=true')
  started=time.monotonic()
  process=subprocess.run(['/usr/libexec/cups/backend/socket','1','test','Backpressure test','1','',str(source)],
                         env=env,capture_output=True,timeout=180)
  elapsed=time.monotonic()-started
  thread.join(35)
  assert process.returncode==0,process.stderr.decode(errors='replace')
 assert not thread.is_alive() and not errors,errors
assert elapsed>=55 and received==payload
print(f'PASS: actual macOS backend delivered all {len(payload):,} bytes after a 55-second receiver pause')
print(f'Elapsed: {elapsed:.1f}s; SHA-256: {hashlib.sha256(received).hexdigest()}')
print('No printer was contacted.')
