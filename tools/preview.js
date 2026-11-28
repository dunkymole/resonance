'use strict';
const fs=require('fs'), {cycle}=require('../App/core');
const pcm=Buffer.from(cycle([5,0,5,0]));
const audio=Buffer.concat(Array(30).fill(pcm));
const header=Buffer.alloc(44);
header.write('RIFF');header.writeUInt32LE(36+audio.length,4);header.write('WAVEfmt ',8);
header.writeUInt32LE(16,16);header.writeUInt16LE(1,20);header.writeUInt16LE(1,22);
header.writeUInt32LE(8000,24);header.writeUInt32LE(8000,28);header.writeUInt16LE(1,32);header.writeUInt16LE(8,34);
header.write('data',36);header.writeUInt32LE(audio.length,40);
fs.writeFileSync(process.argv[2] || 'practice.wav',Buffer.concat([header,audio]));

