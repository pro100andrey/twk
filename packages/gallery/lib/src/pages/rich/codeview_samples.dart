// The CodeView page's samples of the languages past the first fifteen:
// original code written for the page, each short enough for the stage.
part of 'rich.dart';

const _assemblySource = r'''
; Prints a greeting with the write system call.
section .data
msg:    db "hello, twk", 10
len:    equ $ - msg

section .text
global _start

_start:
    mov rax, 1          ; sys_write
    mov rdi, 1          ; stdout
    lea rsi, [rel msg]
    mov rdx, len
    syscall

    mov rax, 60         ; sys_exit
    xor rdi, rdi
    syscall''';

const _cppSource = r'''
#include <iostream>
#include <map>
#include <string>
#include <vector>

// Counts how often each word comes.
std::map<std::string, int> count(const std::vector<std::string>& words) {
    std::map<std::string, int> counts;
    for (const auto& word : words) {
        ++counts[word];
    }
    return counts;
}

int main() {
    std::vector<std::string> words{"a", "b", "a"};
    for (const auto& [word, n] : count(words)) {
        std::cout << word << ": " << n << '\n';
    }
    return 0;
}''';

const _csharpSource = r'''
using System;
using System.Collections.Generic;
using System.Linq;

namespace Board;

/// <summary>A task and who it waits on.</summary>
public record TaskItem(string Title, bool Done, string[] Owners);

public static class Summary
{
    public static string Of(IEnumerable<TaskItem> tasks)
    {
        var waiting = tasks.Where(t => !t.Done).ToList();
        var names = waiting.SelectMany(t => t.Owners).Distinct();
        return $"{waiting.Count} open, waiting on {string.Join(", ", names)}";
    }
}''';

const _groovySource = r'''
// Counts the open tasks of each owner.
class Task {
    String title
    String owner
    boolean done
}

def tasks = [
    new Task(title: 'Ship it', owner: 'user'),
    new Task(title: 'Docs', owner: 'agent', done: true),
    new Task(title: 'Tests', owner: 'user'),
]

def open = tasks.findAll { !it.done }
def byOwner = open.groupBy { it.owner }

byOwner.each { owner, list ->
    println "${owner}: ${list.size()} open"
}''';

const _kotlinSource = r'''
data class Task(val title: String, val done: Boolean = false)

sealed interface Result {
    data class Ok(val open: Int) : Result
    data class Failed(val reason: String) : Result
}

fun summarize(tasks: List<Task>): Result {
    if (tasks.isEmpty()) return Result.Failed("no tasks")
    val open = tasks.count { !it.done }
    return Result.Ok(open)
}

fun main() {
    val tasks = listOf(Task("Ship it"), Task("Docs", true))
    when (val r = summarize(tasks)) {
        is Result.Ok -> println("${r.open} open")
        is Result.Failed -> println(r.reason)
    }
}''';

const _luaSource = '''
-- A tiny stack with a size limit.
local Stack = {}
Stack.__index = Stack

function Stack.new(limit)
  return setmetatable({ items = {}, limit = limit }, Stack)
end

function Stack:push(value)
  if #self.items >= self.limit then
    return nil, "stack is full"
  end
  self.items[#self.items + 1] = value
  return true
end

local s = Stack.new(2)
for i = 1, 3 do
  local ok, err = s:push(i * 10)
  print(i, ok, err)
end''';

const _swiftSource = r'''
import Foundation

struct Task {
    let title: String
    var done = false
}

enum BoardError: Error {
    case empty
}

func open(_ tasks: [Task]) throws -> Int {
    guard !tasks.isEmpty else { throw BoardError.empty }
    return tasks.filter { !$0.done }.count
}

let tasks = [Task(title: "Ship it"), Task(title: "Docs", done: true)]
do {
    print("\(try open(tasks)) open")
} catch {
    print("failed: \(error)")
}''';

const _cmakeSource = '''
cmake_minimum_required(VERSION 3.20)
project(greeter LANGUAGES CXX)

option(GREETER_TESTS "Build the tests" ON)

add_library(greeter src/greeter.cpp)
target_include_directories(greeter PUBLIC include)
target_compile_features(greeter PUBLIC cxx_std_17)

add_executable(hello src/main.cpp)
target_link_libraries(hello PRIVATE greeter)

if(GREETER_TESTS)
  enable_testing()
  add_executable(greeter_test test/greeter_test.cpp)
  target_link_libraries(greeter_test PRIVATE greeter)
  add_test(NAME greeter COMMAND greeter_test)
endif()

install(TARGETS hello DESTINATION bin)''';

const _cssSource = '''
:root {
  --accent: #5b8def;
  --radius: 4px;
}

.card {
  display: grid;
  gap: 0.5rem;
  padding: 1rem 1.5rem;
  border: 1px solid var(--accent);
  border-radius: var(--radius);
}

.card > h2 {
  margin: 0;
  font-size: 1.25em;
}

@media (max-width: 40rem) {
  .card { padding: 0.5rem; }
}''';

const _dockerfileSource = '''
# Builds the app in one image and runs it in a smaller one.
FROM dart:stable AS build
WORKDIR /app
COPY pubspec.* ./
RUN dart pub get
COPY . .
RUN dart compile exe bin/server.dart -o /app/server

FROM debian:stable-slim
ENV PORT=8080
EXPOSE 8080
COPY --from=build /app/server /usr/local/bin/server
USER nobody
HEALTHCHECK --interval=30s CMD ["server", "--ping"]
ENTRYPOINT ["server"]
CMD ["--port", "8080"]''';

const _gomodSource = '''
module example.com/greeter

go 1.22

require (
    github.com/spf13/cobra v1.8.0
    golang.org/x/text v0.14.0
)

require (
    github.com/inconshreveable/mousetrap v1.1.0 // indirect
    github.com/spf13/pflag v1.0.5 // indirect
)

replace example.com/greeter/util => ./util

exclude golang.org/x/text v0.13.0''';

const _htmlSource = '''
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>Greeter</title>
  <style>
    body { font: 16px sans-serif; }
  </style>
</head>
<body>
  <!-- the greeting form -->
  <form id="greet" action="/hello" method="post">
    <label for="name">Your name</label>
    <input id="name" name="name" required>
    <button type="submit">Greet</button>
  </form>
  <script src="app.js" defer></script>
</body>
</html>''';

const _iniSource = '''
; Settings of the greeter.
[server]
host = 127.0.0.1
port = 8080
debug = false

[logging]
level = info
file = /var/log/greeter.log
rotate = true

# a section of its own
[greeting]
text = Hello, world
repeat = 3''';

const _dotenvSource = r'''
# Environment of the greeter.
APP_ENV=production
APP_PORT=8080
APP_SECRET="change me"
DATABASE_URL=postgres://user:pass@localhost:5432/greeter

# logging
LOG_LEVEL=info
LOG_FILE='/var/log/greeter.log'

export TZ=UTC
GREETING="Hello, ${USER}"
EMPTY=''';

const _ldSource = '''
/* Memory map of a small board. */
ENTRY(_start)

MEMORY
{
    FLASH (rx)  : ORIGIN = 0x08000000, LENGTH = 256K
    RAM   (rwx) : ORIGIN = 0x20000000, LENGTH = 64K
}

SECTIONS
{
    .text : {
        KEEP(*(.vectors))
        *(.text*)
        *(.rodata*)
    } > FLASH

    .data : {
        _sdata = .;
        *(.data*)
        _edata = .;
    } > RAM AT > FLASH
}''';

const _makefileSource = r'''
CC := gcc
CFLAGS ?= -O2 -Wall
SRC := $(wildcard src/*.c)
OBJ := $(SRC:src/%.c=build/%.o)

.PHONY: all clean test

all: build/greeter

build/greeter: $(OBJ)
	$(CC) $(CFLAGS) -o $@ $^

build/%.o: src/%.c | build
	$(CC) $(CFLAGS) -c -o $@ $<

build:
	mkdir -p $@

test: all
	./build/greeter --self-test

clean:
	rm -rf build''';

const _markdownSource = '''
# Greeter

A small program that says *hello* to **everyone**.

## Install

1. Download the [release](https://example.com/greeter).
2. Put `greeter` on your `PATH`.

## Usage

```sh
greeter --name world
```

> Tip: `--help` lists every flag.

- [x] greet the world
- [ ] greet the moon''';

const _tomlSource = '''
# Settings of the greeter.
title = "Greeter"
version = "1.4.0"

[server]
host = "127.0.0.1"
port = 8080
debug = false

[logging]
level = "info"
targets = ["stderr", "file"]

[[greeting]]
language = "en"
text = "Hello"

[[greeting]]
language = "de"
text = "Hallo"''';
