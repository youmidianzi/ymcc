// Give each mock a private copy of the runtime with two ephemeral loopback ports.
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { createServer } from 'node:net';
import { once } from 'node:events';

export async function unusedPort(exclude = 0) {
  for (;;) {
    const srv = createServer().listen(0, '127.0.0.1');
    await once(srv, 'listening');
    const { port } = srv.address();
    await new Promise(resolve => srv.close(resolve));
    if (![18751,18752,exclude].includes(port)) return port;
  }
}

export async function mockRuntime(dest, port, legacyPort, {
  manufacturer = 'Dell Inc.', model = 'Alienware 16 Area-51 AA16250'
} = {}) {
  legacyPort ??= await unusedPort(port);
  if ([port,legacyPort].some(p => p < 1024 || [18751,18752].includes(p)) || port === legacyPort) throw Error('Use isolated ports');
  const src = readFileSync(new URL('../YMCC-Runtime.ps1',import.meta.url),'utf8');
  const body = src.replace('YmccPort = 18752','YmccPort = '+port).replace('PreviousPort = 18751','PreviousPort = '+legacyPort);
  if (!body.includes('YmccPort = '+port) || !body.includes('PreviousPort = '+legacyPort)) throw Error('Bad mock ports');
  // Freeze only the system identity in the disposable copy. Each mock CLI still
  // supplies its own controller list, including G16, AA18250 and hot-plug cases.
  const models = readFileSync(new URL('../YMCC-Models.ps1', import.meta.url), 'utf8');
  const quote = value => "'" + value.replaceAll("'", "''") + "'";
  const identity = `function Get-YmccLocalComputer { @{Manufacturer=${quote(manufacturer)};Model=${quote(model)};PCSystemType=2} }`;
  writeFileSync(join(dirname(dest), 'YMCC-Models.ps1'), models + '\n' + identity + '\n');
  writeFileSync(dest, body);
}
