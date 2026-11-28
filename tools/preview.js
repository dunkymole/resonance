'use strict';
const fs=require('fs'), {cycle,ambience,audioHz,playbackGain}=require('../App/core');
const pcm=cycle([4,0,6,0],process.argv[3]||'bells'),bed=ambience(process.argv[4]||'stream');
const audio=Buffer.alloc(300*audioHz*2);
for(let i=0;i<audio.length/2;i++)audio.writeInt16LE(Math.trunc(pcm[i%pcm.length]*playbackGain(i,audio.length/2)+.35*bed[i%bed.length]),2*i);
const header=Buffer.alloc(44);
header.write('RIFF');header.writeUInt32LE(36+audio.length,4);header.write('WAVEfmt ',8);
header.writeUInt32LE(16,16);header.writeUInt16LE(1,20);header.writeUInt16LE(1,22);
header.writeUInt32LE(audioHz,24);header.writeUInt32LE(audioHz*2,28);header.writeUInt16LE(2,32);header.writeUInt16LE(16,34);
header.write('data',36);header.writeUInt32LE(audio.length,40);
fs.writeFileSync(process.argv[2] || 'practice.wav',Buffer.concat([header,audio]));

