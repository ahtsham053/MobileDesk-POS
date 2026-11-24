import js from '@eslint/js';
import tseslint from 'typescript-eslint';
export default tseslint.config({ignores:['dist/**','node_modules/**','supabase/functions/**','work/**']},js.configs.recommended,...tseslint.configs.recommended,{files:['scripts/**/*.mjs'],languageOptions:{globals:{process:'readonly',console:'readonly',Buffer:'readonly',crypto:'readonly'}}},{files:['**/*.{ts,tsx}'],rules:{'@typescript-eslint/no-explicit-any':'error'}});
