import react from '@vitejs/plugin-react'
import { defineConfig } from 'vite'
import { servidorLocal } from './pruebas/servidor_local'

export default defineConfig(({ mode }) => ({
  base: './',
  plugins: [react(), mode === 'ensayo' && servidorLocal()],
}))
