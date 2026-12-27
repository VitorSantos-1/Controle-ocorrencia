@echo off
title Instalar Servidor neste PC - Formulario CPD
rem ============================================================================
rem  De 2 cliques neste arquivo no novo PC/Notebook que sera o SERVIDOR do CPD.
rem  Ele instala e libera o MySQL na porta 3306 para a rede, importa o backup,
rem  instala o Formulario CPD neste PC e gera os atalhos atualizados das lojas!
rem ============================================================================
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0deploy\instalar-servidor-cpd.ps1"
