@echo off
title Exportar Backup - Formulario CPD
rem ============================================================================
rem  Rode este arquivo no PC ANTIGO antes de copiar a pasta para o PC novo,
rem  para levar todos os recebimentos, notas, fornecedores e usuarios do CPD!
rem ============================================================================
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0deploy\exportar-backup-cpd.ps1"
