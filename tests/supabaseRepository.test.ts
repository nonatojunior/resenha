import { describe, expect, it } from 'vitest';
import { joinFailure } from '../src/services/supabaseRepository';

describe('joinFailure', () => {
  it('transforma o erro devolvido por join_room em AppError', () => {
    expect(joinFailure({ error: 'INVALID_ACCESS_CODE' })?.code).toBe('INVALID_ACCESS_CODE');
  });

  it('ignora respostas de entrada bem-sucedidas', () => {
    expect(joinFailure({ token: 'abc', session: {} })).toBeNull();
    expect(joinFailure(null)).toBeNull();
  });
});
