import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { after, before, beforeEach, test } from 'node:test';

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import { doc, serverTimestamp, setDoc } from 'firebase/firestore';

const projectId = 'demo-task-mate-rules';
const conversationId = 'direct-alice-bob';
const audioUrl =
  'https://res.cloudinary.com/mr5ddhj5/video/upload/voice.m4a';
let testEnv;

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId,
    firestore: {
      rules: await readFile(new URL('../firestore.rules', import.meta.url), 'utf8'),
    },
  });
});

beforeEach(async () => {
  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'conversations', conversationId), {
      memberIds: ['alice', 'bob'],
      isGroup: false,
    });
  });
});

after(async () => {
  await testEnv.cleanup();
});

function messageRef(db, id) {
  return doc(db, 'conversations', conversationId, 'messages', id);
}

function textMessage(senderId = 'alice', text = 'Hello') {
  return {
    senderId,
    text,
    sentAt: serverTimestamp(),
  };
}

function audioMessage(senderId = 'alice', overrides = {}) {
  return {
    id: 'audio-1',
    senderId,
    type: 'audio',
    audioUrl,
    audioDurationSeconds: 12,
    sentAt: serverTimestamp(),
    ...overrides,
  };
}

test('conversation members can create text and audio messages', async () => {
  const db = testEnv.authenticatedContext('alice').firestore();

  await assertSucceeds(setDoc(messageRef(db, 'text-1'), textMessage()));
  await assertSucceeds(setDoc(messageRef(db, 'audio-1'), audioMessage()));
});

test('text and audio duration limits are inclusive', async () => {
  const db = testEnv.authenticatedContext('alice').firestore();

  await assertSucceeds(
    setDoc(messageRef(db, 'text-max'), textMessage('alice', 'x'.repeat(2000))),
  );
  await assertSucceeds(
    setDoc(
      messageRef(db, 'audio-max'),
      audioMessage('alice', { id: 'audio-max', audioDurationSeconds: 60 }),
    ),
  );
});

test('unauthenticated users and non-members cannot create messages', async () => {
  const anonymousDb = testEnv.unauthenticatedContext().firestore();
  const outsiderDb = testEnv.authenticatedContext('carol').firestore();

  await assertFails(
    setDoc(messageRef(anonymousDb, 'anonymous-text'), textMessage()),
  );
  await assertFails(
    setDoc(messageRef(outsiderDb, 'outsider-audio'), audioMessage('carol')),
  );
});

test('text messages reject blank, oversized, spoofed, or extra fields', async () => {
  const db = testEnv.authenticatedContext('alice').firestore();

  await assertFails(setDoc(messageRef(db, 'blank-text'), textMessage('alice', '')));
  await assertFails(
    setDoc(messageRef(db, 'long-text'), textMessage('alice', 'x'.repeat(2001))),
  );
  await assertFails(
    setDoc(messageRef(db, 'spoofed-text'), textMessage('bob')),
  );
  await assertFails(
    setDoc(messageRef(db, 'extra-text'), {
      ...textMessage(),
      unexpected: true,
    }),
  );
});

test('audio messages reject invalid URLs, durations, types, and fields', async () => {
  const db = testEnv.authenticatedContext('alice').firestore();
  const invalidMessages = [
    { audioUrl: '' },
    { audioUrl: 'http://res.cloudinary.com/mr5ddhj5/voice.m4a' },
    { audioUrl: 'https://example.com/voice.m4a' },
    { audioDurationSeconds: 0 },
    { audioDurationSeconds: 61 },
    { audioDurationSeconds: 1.5 },
    { type: 'text' },
    { unexpected: true },
    { senderId: 'bob' },
  ];

  for (const [index, overrides] of invalidMessages.entries()) {
    await assertFails(
      setDoc(
        messageRef(db, `invalid-audio-${index}`),
        audioMessage('alice', overrides),
      ),
    );
  }
});

test('message timestamps must be server timestamps', async () => {
  const db = testEnv.authenticatedContext('alice').firestore();

  await assertFails(
    setDoc(messageRef(db, 'client-time'), {
      senderId: 'alice',
      text: 'Hello',
      sentAt: new Date(),
    }),
  );
});
