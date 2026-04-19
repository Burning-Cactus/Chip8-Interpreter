package main

import "core:fmt"
import "core:os"
import "core:time"
import rand "core:math/rand"

import rl "vendor:raylib"

windowSize := [2]i32{ 768, 384 }
displaySize :: [2]u32{ 64, 32 }
windowScale := f32(windowSize.x / i32(displaySize.x))

Interpreter :: struct {
	registers: [16]u8,
	delayTimer: u8,
	soundTimer: u8,
	pc: u16,
	i: u16,
	stack: [16]u16,
	sp: u8,
	display: [displaySize.x*displaySize.y]u32,
	memory: [4096]u8,
}

main :: proc() {
	log, err := os.create("output/log.txt")
	if err != 0 {
		os.exit(1)
	}
	defer os.close(log)

	chip8 := Interpreter{}
	ok := initChip8(&chip8)
	if !ok do os.exit(1)

	//memDump, err2 := os.create("output/appMem.txt")
	//if err2 != 0 {
		//os.exit(1)
	//}
	//fmt.fprintf(memDump, "%x\n", appMem)
	//os.close(memDump)
	rl.InitWindow(windowSize.x, windowSize.y, "CHIP-8")
	rl.SetTargetFPS(60)
	screenImg := rl.Image{
		data = raw_data(&(chip8.display)),
		width = i32(displaySize.x),
		height = i32(displaySize.y),
		mipmaps = 1,
		format = .UNCOMPRESSED_R8G8B8A8,
	}
	screenTex := rl.LoadTextureFromImage(screenImg)

	// Execute 700 instructions per second
	clockSpeed: time.Duration : time.Second / 700
	timerSpeed: time.Duration : time.Second / 60

	lastTimerTimestamp: time.Duration
	lastClockTimestamp: time.Duration

	running: bool = true
	for running && !rl.WindowShouldClose() {
		timestamp := time.Duration(time.time_to_unix_nano(time.now()))
		if timestamp - lastTimerTimestamp > timerSpeed {
			if chip8.delayTimer > 0 do chip8.delayTimer -= 1
			if chip8.soundTimer > 0 do chip8.soundTimer -= 1
			lastTimerTimestamp += timerSpeed
		}
		if timestamp - lastClockTimestamp > clockSpeed {
			consumeInstruction(&chip8)
			rl.UpdateTexture(screenTex, raw_data(&(chip8.display)))

			rl.BeginDrawing()
			rl.DrawTextureEx(screenTex, {0, 0}, 0, windowScale, rl.WHITE)
			rl.EndDrawing()
			lastClockTimestamp += clockSpeed
		}
	}
	rl.CloseWindow()
}

consumeInstruction :: proc(chip8: ^Interpreter) {
	// Fetch the instruction
	instr := chip8.memory[chip8.pc:chip8.pc+2]
	chip8.pc += 2

	opcode := instr[0] >> 4
	r0 := instr[0] & 0xF
	r1 := instr[1] >> 4
	n := instr[1] & 0xF // The last 4 bits
	nn := instr[1]
	nnn := (u16(r0) << 8) + u16(nn)

	//fmt.printf("Instruction: %x Opcode: %x\n", instr, opcode)

	switch opcode {
	case 0: 
		switch nnn {
		case 0x0E0:
			// Clear display
			for i in 0..<displaySize.x*displaySize.y {
				chip8.display[i] = 0
			}
		case 0x0EE: // Return
			chip8.sp -= 1
			chip8.pc = chip8.stack[chip8.sp]
		}
	case 0x1: // Jump
		chip8.pc = nnn
	case 0x2: // Call subroutine
		chip8.stack[chip8.sp] = chip8.pc
		chip8.sp += 1
	case 0x3: // Skip if equal
		if chip8.registers[r0] == nn do chip8.pc += 2
	case 0x4: // Skip if not equal
		if chip8.registers[r0] != nn do chip8.pc += 2
	case 0x5: // Skip if register values equal
		if chip8.registers[r0] == chip8.registers[r1] do chip8.pc += 2
	case 0x9: // Skip if not equal
		if chip8.registers[r0] != chip8.registers[r1] do chip8.pc += 2
	case 0x6: // Load immediate
		chip8.registers[r0] = nn
	case 0x7: // Add immediate
		chip8.registers[r0] += nn
	case 0x8: // Logical instructions
		v0 := chip8.registers[r0]
		v1 := chip8.registers[r1]
		switch n {
		case 0:
			v0 = v1
		case 1:
			v0 |= v1
		case 2:
			v0 &= v1
		case 3:
			v0 ~= v1
		case 4:
			v0 += v1
		case 5:
			v0 = v0 - v1
		case 7:
			v0 = v1 - v0
		case 6:
			chip8.registers[15] = v1 & 1
			v0 = v1 >> 1
		case 0xE:
			chip8.registers[15] = v1 & 0x80
			v0 = v1 << 1
		}
		chip8.registers[r0] = v0
	case 0xA: // Load to index register
		// Limit the index register to 12 bits to prevent a memory overflow.
		chip8.i = nnn & 0xFFF
		//fmt.fprintf(log, "Index reloaded: %d\n", nnn)
	case 0xB: // Jump with offset
		// This instruction changes on later architectures (CHIP-48 and SUPER-CHIP)
		v0 := chip8.registers[r0]
		chip8.pc = nnn + u16(v0)
	case 0xC: // Random
		r := rand.uint32()
		chip8.registers[r0] = u8(r & u32(nn))
	case 0xD: // Draw a sprite
		// The starting coordinates of the sprite can wrap.
		// However, the rest of the sprite must be clipped.
		x := u32(chip8.registers[r0]) % displaySize.x
		y := u32(chip8.registers[r1]) % displaySize.y
		lengthY := u32(n)
		if y + lengthY > displaySize.y do lengthY = displaySize.y - y
		lengthX: u32 = 8
		if lengthX > displaySize.x do lengthX = displaySize.x - x

		chip8.registers[15] = 0
		for j in 0..<lengthY {
			row := chip8.memory[chip8.i + u16(j)]
			for i in 0..<lengthX {
				bit := row >> (7 - (i)) & 1
				if bit == 0 do continue
				// Flip the pixel if the sprite draws to it.
				idx := (y + j) * displaySize.x + (x + i)
				value := chip8.display[idx]
				if value == 0 do value = 0xFFFFFFFF
				else {
					value = 0
					// If the pixel is set to 0, set the flag register to 1.
					chip8.registers[15] = 1
				}
				chip8.display[idx] = value
			}
		}
	case 0xE:
		v0 := chip8.registers[r0]
		if nn == 0x9E {
			if isKeyDown(v0) do chip8.pc += 2
		} else if nn == 0xA1 {
			if !isKeyDown(v0) do chip8.pc += 2
		}
	case 0xF:
		v0 := chip8.registers[r0]
		switch nn {
		case 0x07:
			chip8.registers[r0] = chip8.delayTimer
		case 0x15:
			chip8.delayTimer = v0
		case 0x18:
			chip8.soundTimer = v0
		case 0x1E:
			// This instruction is different on COSMAC and Amiga. We'll do it the Amiga way.
			idx := chip8.i + u16(v0)
			chip8.i = idx & 0xFFF
			// If value in r0 is greater than 0xFFF, set flag to 1.
			if idx != chip8.i do chip8.registers[15] = 1
		case 0x0A: // Wait for key press
			keyPress := getInput()
			// This instruction blocks until a key is pressed.
			if keyPress == -1 do chip8.pc -= 2
			else do chip8.registers[r0] = u8(keyPress)
		case 0x29: // Load font char
			chip8.i = 80 + u16(v0)
		case 0x33: // Convert binary to decimal and store in memory at index i
			firstDigit: u16 = u16(v0) / 100
			secondDigit: u16 = u16(v0 / 10) % 10
			thirdDigit: u16 = u16(v0) % 10
			chip8.i = (firstDigit << 8) + (secondDigit << 4) + thirdDigit
		case 0x55: // Store data
			// On older versions of Chip-8, each iteration would increment I instead of using arithmetic.
			for idx in 0..=r0 {
				chip8.memory[chip8.i + u16(idx)] = chip8.registers[idx]
			}
		case 0x65: // Load data
			for idx in 0..=r0 {
				chip8.memory[chip8.i + u16(idx)] = chip8.registers[idx]
			}
		}
	case:
		fmt.printf("Unknown instruction! Opcode: %x\n", opcode)
	}
}


// Return -1 on failure
getInput :: proc() -> i8 {
	keyMap: []rl.KeyboardKey = {.X, .ONE, .TWO, .THREE, .Q, .W, .E, .A, .S, .D, .Z, .C, .FOUR, .R, .F, .V }
	keyPress := rl.GetKeyPressed()
	for keyPress != .KEY_NULL {
		for i in 1..<16 {
			if keyPress == keyMap[i] do return i8(i)
		}
		keyPress = rl.GetKeyPressed()
	}
	return -1
}

isKeyDown :: proc(key: u8) -> bool {
	keyMap: []rl.KeyboardKey = {.X, .ONE, .TWO, .THREE, .Q, .W, .E, .A, .S, .D, .Z, .C, .FOUR, .R, .F, .V }
	keyCode := keyMap[key]
	return rl.IsKeyDown(keyCode)
}

// Return false for failure
initChip8 :: proc(chip8: ^Interpreter) -> bool {
	chip8.pc = 512
	fontMem := chip8.memory[80:160]
	setFonts(fontMem)
	appMem := chip8.memory[512:]
	ok := loadProgram(appMem)
	return ok
}

// Pass a slice of memory to read the program into.
loadProgram :: proc(appSlice: []u8) -> bool {
	data, err := os.read_entire_file_from_path("apps/IBM Logo.ch8", context.allocator)
	defer delete(data, context.allocator)
	if err != 0 {
		fmt.printf("Failed to read file.")
		return false
	}
	if len(appSlice) < len(data) {
		fmt.printf("The program is to big. Abort.")
		return false
	}
	copy(appSlice, data)
	return true
}

setFonts :: proc(fontSlice: []u8) {
	fmt.printf("Font Mem size: %d\n", len(fontSlice))
	fonts := [80]u8{
		0xF0, 0x90, 0x90, 0x90, 0xF0, // 0
		0x20, 0x60, 0x20, 0x20, 0x70, // 1
		0xF0, 0x10, 0xF0, 0x80, 0xF0, // 2
		0xF0, 0x10, 0xF0, 0x10, 0xF0, // 3
		0x90, 0x90, 0xF0, 0x10, 0x10, // 4
		0xF0, 0x80, 0xF0, 0x10, 0xF0, // 5
		0xF0, 0x80, 0xF0, 0x90, 0xF0, // 6
		0xF0, 0x10, 0x20, 0x40, 0x40, // 7
		0xF0, 0x90, 0xF0, 0x90, 0xF0, // 8
		0xF0, 0x90, 0xF0, 0x10, 0xF0, // 9
		0xF0, 0x90, 0xF0, 0x90, 0x90, // A
		0xE0, 0x90, 0xE0, 0x90, 0xE0, // B
		0xF0, 0x80, 0x80, 0x80, 0xF0, // C
		0xE0, 0x90, 0x90, 0x90, 0xE0, // D
		0xF0, 0x80, 0xF0, 0x80, 0xF0, // E
		0xF0, 0x80, 0xF0, 0x80, 0x80, // F
	}
	copy(fontSlice, fonts[0:80])
}
